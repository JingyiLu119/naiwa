#!/usr/bin/env python3
"""Compatibility launcher for Windows and legacy exports. The persistent Mac player uses wardrobe.py."""
import argparse
from contextlib import contextmanager
import io
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import time
import uuid

from PIL import Image, ImageOps

import wardrobe
from laugh_frames import UnsupportedPose

VIEWERS = Path(__file__).resolve().parent / "viewer"
PACKAGE = "Naiwa-Desktop-Pet"
MARKER = ".naiwa-desktop-v1"
MAX_WAIT_SECONDS = 12

MAC_START = """#!/bin/sh
set -eu
contents=$(CDPATH= cd "$(dirname "$0")/.." && pwd -P)
resources="$contents/Resources"
parent=$(CDPATH= cd "$contents/../.." && pwd -P)
image="$resources/pet.png"
if [ -f "$parent/.naiwa-desktop-v1" ] && [ -f "$parent/pet.png" ]; then
    image="$parent/pet.png"
fi
exec /usr/bin/osascript -l JavaScript "$resources/macos-pet.js" "$image"
"""
WINDOWS_START = """@echo off
start "" "%SystemRoot%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe" -NoLogo -NoProfile -NonInteractive -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0windows-pet.ps1"{portable_flag}
"""


def local_platform():
    return {"darwin": "macos", "win32": "windows"}.get(sys.platform)


def app_data(target):
    if target == "macos":
        return Path.home() / "Library" / "Application Support" / "NaiwaWardrobe"
    return Path(os.environ.get("LOCALAPPDATA") or Path.home() / "AppData" / "Local") / "NaiwaWardrobe"


def write_file(path, data, executable=False):
    """Replace a complete file, including when a viewer is refreshing the same outfit."""
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.is_file() and path.read_bytes() == data:
        if executable:
            path.chmod(0o755)
        return
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".naiwa-", delete=False) as f:
        temp = Path(f.name)
        try:
            f.write(data)
            f.flush()
        except BaseException:
            f.close()
            temp.unlink(missing_ok=True)
            raise
    try:
        if executable:
            temp.chmod(0o755)
        for attempt in range(15):
            try:
                temp.replace(path)
                break
            except PermissionError:
                if os.name != "nt" or attempt == 14:
                    raise
                time.sleep(.045)
    finally:
        temp.unlink(missing_ok=True)


@contextmanager
def folder_lock(parent):
    """Serialize installs, including the first one. OS releases the lock after a crash."""
    parent.mkdir(parents=True, exist_ok=True)
    with (parent / ".naiwa-pet-install.lock").open("a+b") as lock:
        if os.name == "nt":
            import msvcrt
            if lock.seek(0, os.SEEK_END) == 0:
                lock.write(b"0")
                lock.flush()
            for attempt in range(150):
                try:
                    lock.seek(0)
                    msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
                    break
                except OSError:
                    if attempt == 149:
                        raise
                    time.sleep(.15)
        else:
            import fcntl
            fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def prepare_sprite(path):
    with Image.open(path) as source:
        sprite = ImageOps.exif_transpose(source).convert("RGBA")
    alpha = sprite.getchannel("A")
    bounds = alpha.getbbox()
    if not bounds or alpha.getextrema()[0] != 0:
        raise ValueError("Use the transparent try-on PNG produced by dress.py.")
    sprite = sprite.crop(bounds)
    sprite.thumbnail((640, 640), Image.Resampling.LANCZOS)
    stream = io.BytesIO()
    sprite.save(stream, "PNG")
    return stream.getvalue()


def windows_outfit(image, name, supplied_frames):
    with tempfile.TemporaryDirectory(prefix="naiwa-windows-") as tmp:
        with Image.open(image) as source:
            if max(source.size) > wardrobe.MAX_SIDE or source.getexif().get(274, 1) != 1:
                # The standalone viewer also accepts large and rotated custom sprites.
                scaled = ImageOps.exif_transpose(source).convert("RGBA")
                scaled.thumbnail((wardrobe.MAX_SIDE, wardrobe.MAX_SIDE), Image.Resampling.LANCZOS)
                image = Path(tmp) / "outfit.png"
                scaled.save(image)
        try:
            return wardrobe.outfit(image, name, supplied_frames, static=False)
        except UnsupportedPose:
            # The fixed character has matching laugh animation. Existing custom
            # portraits remain wearable as still images unless frames were supplied.
            return wardrobe.outfit(image, name, None, static=True)


def make_launcher(directory, target, photo, revision, portable=False):
    if target == "windows":
        write_file(directory / "windows-pet.ps1", (VIEWERS / "windows-pet.ps1").read_bytes())
        launcher = directory / "Start-Naiwa.cmd"
        start = WINDOWS_START.format(portable_flag=" -Portable" if portable else "")
        write_file(launcher, start.replace("\n", "\r\n").encode("ascii"))
        return launcher
    launcher = directory / "Naiwa.app"
    contents = launcher / "Contents"
    properties = {
        "CFBundleExecutable": "Naiwa",
        "CFBundleIdentifier": "app.naiwawardrobe.pet",
        "CFBundleName": "Naiwa",
        "CFBundleDisplayName": "奶蛙桌宠",
        "CFBundleVersion": "1",
        "CFBundlePackageType": "APPL",
        "LSUIElement": True,
        "NSHighResolutionCapable": True,
    }
    write_file(contents / "Info.plist", plistlib.dumps(properties))
    resources = contents / "Resources"
    write_file(resources / "macos-pet.js", (VIEWERS / "macos-pet.js").read_bytes())
    # A copied .app can also display the outfit when separated from the outer folder.
    write_file(resources / "pet.png", photo)
    write_file(resources / "revision.txt", revision.encode("ascii"))
    write_file(contents / "MacOS" / "Naiwa", MAC_START.encode("ascii"), executable=True)
    return launcher


def acknowledged(directory, revision, seconds):
    until = time.monotonic() + seconds
    while True:
        try:
            token = (directory / "shown.txt").read_text(encoding="utf-8-sig").strip()
            if token == revision or (revision is None and len(token) == 32 and all(c in "0123456789abcdef" for c in token)):
                return token
        except (OSError, UnicodeError):
            pass
        if time.monotonic() >= until:
            return False
        time.sleep(.12)


def start_viewer(directory, target, launcher):
    if target == "macos":
        script = launcher / "Contents" / "Resources" / "macos-pet.js"
        with (directory / "viewer.log").open("ab") as log:
            return subprocess.Popen(
                ["/usr/bin/osascript", "-l", "JavaScript", str(script), str(directory / "pet.png")],
                cwd=directory, stdin=subprocess.DEVNULL, stdout=log, stderr=log,
                start_new_session=True, close_fds=True,
            )
    powershell = Path(os.environ["SystemRoot"]) / "System32" / "WindowsPowerShell" / "v1.0" / "powershell.exe"
    args = [str(powershell), "-NoLogo", "-NoProfile", "-NonInteractive", "-STA",
            "-ExecutionPolicy", "Bypass", "-File", str(directory / "windows-pet.ps1")]
    with (directory / "viewer.log").open("ab") as log:
        return subprocess.Popen(
            args, cwd=directory, stdin=subprocess.DEVNULL, stdout=log, stderr=log,
            creationflags=subprocess.CREATE_NO_WINDOW | subprocess.CREATE_NEW_PROCESS_GROUP,
            close_fds=True,
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--image", type=Path, help="Transparent dressed PNG.")
    source.add_argument("--start", action="store_true", help="Open the initial or current Windows wardrobe.")
    source.add_argument("--wear", type=Path, help="Apply an existing .naiwa outfit on Windows.")
    parser.add_argument("--frames", type=Path, help="Existing Windows outfit animation directory for a custom portrait.")
    parser.add_argument("--name", default="奶蛙", help="Name for this outfit.")
    parser.add_argument("--platform", choices=("macos", "windows"), default=local_platform())
    parser.add_argument("--output-root", type=Path, help="Parent folder for the standalone pet.")
    parser.add_argument("--no-launch", action="store_true", help="Prepare a portable pet without starting it.")
    args = parser.parse_args()
    if not args.platform or (not args.no_launch and args.platform != local_platform()):
        parser.error("Launch on a local macOS or Windows desktop, or export with --platform and --no-launch.")
    if args.no_launch and args.platform != local_platform() and args.output_root is None:
        parser.error("Specify --output-root when exporting for another operating system.")
    if (args.wear or args.frames) and (args.platform != "windows" or args.no_launch):
        parser.error("--wear and --frames are available when applying an outfit on Windows")
    if args.start and args.platform != "windows":
        parser.error("On a local Mac, use wardrobe.py --start")
    if (args.wear or args.start) and args.frames:
        parser.error("A .naiwa outfit already contains its animation")
    parent = (args.output_root or app_data(args.platform)).expanduser().resolve()
    directory = parent / PACKAGE
    try:
        gallery = args.platform == "windows" and not args.no_launch
        with folder_lock(parent):
            marker = directory / MARKER
            directory.mkdir(exist_ok=True)
            if not marker.is_file() and any(directory.iterdir()):
                raise ValueError(f"Destination contains unrelated files: {directory}. Choose another output root.")
            write_file(marker, b"Naiwa desktop pet\n")
            if args.platform == "windows":
                # A portable folder is self-contained after the user copies it to another PC.
                wardrobe.seed_starters(parent if gallery else directory)
            revision_path = directory / "revision.txt"
            sprite_path = directory / "pet.png"
            resume = args.start and revision_path.is_file() and sprite_path.is_file()
            if resume:
                # Keep the WPF gallery choice, which is associated with this exact base revision.
                revision = revision_path.read_text(encoding="ascii").strip()
                photo = None
            else:
                if args.wear or args.start:
                    payload = args.wear or wardrobe.STARTER_DIR / wardrobe.STARTER_FILES[0]
                    data, doc = wardrobe.read_outfit(payload)
                    name, source_revision, idle = doc["name"], doc["revision"], doc["idle"]
                    frame_count = len(doc["frames"])
                    photo = prepare_sprite(io.BytesIO(idle))
                    revision = source_revision if args.start else uuid.uuid4().hex
                else:
                    name = args.name
                    photo = prepare_sprite(args.image)
                    if gallery:
                        source_revision, frame_count, data, idle = windows_outfit(args.image, name, args.frames)
                        revision = source_revision
                    else:
                        revision = uuid.uuid4().hex
                if gallery:
                    saved, preview = wardrobe.collect(wardrobe.collection_paths(parent, name, source_revision), data, idle)
            launcher = make_launcher(directory, args.platform, photo, revision, portable=args.no_launch)
            result = {"status": "exported", "platform": args.platform,
                      "directory": str(directory), "launcher": str(launcher), "revision": revision}
            if not resume:
                write_file(sprite_path, photo)
                write_file(revision_path, revision.encode("ascii"))
                result["outfit"] = name
                if gallery:
                    result.update(collection_file=str(saved), preview_file=str(preview),
                                  outfit_revision=source_revision, frame_count=frame_count)
            if not args.no_launch:
                try:
                    child = None
                    expected = revision
                    if resume:
                        # Ask the active window for a fresh token. A closed viewer may
                        # have left an old receipt, and the user may have selected a
                        # different outfit in WPF since the last CLI invocation.
                        (directory / "shown.txt").unlink(missing_ok=True)
                        expected = None
                    visible = acknowledged(directory, expected, 1.25)
                    if not visible:
                        child = start_viewer(directory, args.platform, launcher)
                        visible = acknowledged(directory, expected, MAX_WAIT_SECONDS)
                    result["status"] = "visible" if visible else "unconfirmed"
                    if visible:
                        result["revision"] = visible
                    if not visible and child is not None:
                        result["viewer_exit_code"] = child.poll()
                except (OSError, subprocess.SubprocessError) as exc:
                    result.update(status="unconfirmed", error=str(exc))
            # ASCII escapes keep machine-readable output usable on localized Windows consoles.
            print(json.dumps(result))
            return 2 if result["status"] == "unconfirmed" else 0
    except (OSError, ValueError, Image.DecompressionBombError) as exc:
        parser.exit(1, f"Desktop pet preparation failed: {exc}\n")


if __name__ == "__main__":
    sys.exit(main())
