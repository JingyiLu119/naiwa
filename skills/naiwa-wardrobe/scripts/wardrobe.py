#!/usr/bin/env python3
"""Update the current Mac desktop pet, or export just one portable .naiwa outfit."""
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

from PIL import Image

SCRIPTS = Path(__file__).resolve().parent
DEFAULT_ROOT = Path.home() / "Library" / "Application Support" / "NaiwaWardrobe" / "Live"
BUNDLE_ID = "app.naiwawardrobe.live"
MAX_SIDE = 2048
MAX_FRAME_COUNT = 32
MAX_DOCUMENT = 64 * 1024 * 1024


def read_png(path):
    with Image.open(path) as source:
        if max(source.size) > MAX_SIDE or source.width * source.height > MAX_SIDE ** 2:
            raise ValueError(f"Image exceeds {MAX_SIDE}px: {path.name}")
        rgba = source.convert("RGBA")
        low, high = rgba.getchannel("A").getextrema()
        if low != 0 or high == 0:
            raise ValueError(f"A visible pet on a transparent background is required: {path.name}")
        if source.format == "PNG" and source.mode == "RGBA" and getattr(source, "n_frames", 1) == 1:
            return path.read_bytes(), rgba.size
        out = io.BytesIO()
        rgba.save(out, format="PNG")
        return out.getvalue(), rgba.size


def outfit(image, name, supplied_frames, static):
    idle, size = read_png(image)
    frames = []
    with tempfile.TemporaryDirectory(prefix="naiwa-frames-") as temp:
        directory = supplied_frames
        if directory is None and not static:
            from laugh_frames import render_frames
            directory = Path(temp)
            render_frames(image, directory)
        if directory is not None:
            if not directory.is_dir():
                raise ValueError("The supplied animation folder is missing")
            files = sorted(directory.glob("laugh-*.png"))
            if not 2 <= len(files) <= MAX_FRAME_COUNT:
                raise ValueError(f"Expected 2 to {MAX_FRAME_COUNT} laugh frames")
            if [p.name for p in files] != [f"laugh-{i:02d}.png" for i in range(len(files))]:
                raise ValueError("Frame names must be consecutive, starting with laugh-00.png")
            for file in files:
                frame, frame_size = read_png(file)
                if frame_size != size:
                    raise ValueError(f"Frame dimensions do not match the idle pet: {file.name}")
                frames.append(frame)
    revision = uuid.uuid4().hex
    if sum(map(len, frames)) + len(idle) > MAX_DOCUMENT - 8192:
        raise ValueError("The outfit is too large")
    doc = {"format": "naiwa.outfit.v1", "name": name, "revision": revision, "idle": idle, "frames": frames}
    return revision, len(frames), plistlib.dumps(doc, fmt=plistlib.FMT_BINARY, sort_keys=False)


def atomic_write(dest, data):
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(prefix=".naiwa-stage-", dir=dest.parent, delete=False) as f:
        stage = Path(f.name)
        try:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        except BaseException:
            stage.unlink(missing_ok=True)
            raise
    try:
        os.replace(stage, dest)
    finally:
        stage.unlink(missing_ok=True)


@contextmanager
def writer_lock(root):
    import fcntl
    root.mkdir(parents=True, exist_ok=True)
    with (root / ".outfit-writer.lock").open("a+b") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def wait_shown(root, revision, seconds):
    until = time.monotonic() + seconds
    while True:
        try:
            info = json.loads((root / "shown.json").read_text(encoding="utf-8"))
            if (isinstance(info, dict) and info.get("revision") == revision and
                    isinstance(info.get("pid"), int) and info["pid"] > 0 and info.get("window_number", 0) > 0):
                return info
        except (OSError, ValueError, TypeError):
            pass
        if time.monotonic() >= until:
            return None
        time.sleep(.08)


def installed_player(root):
    destination = root.parent / "Player-v4" / "Naiwa.app"
    if destination.exists():
        if not (destination / "Contents" / "MacOS" / "Naiwa").is_file():
            raise ValueError(f"The installed viewer is incomplete: {destination}")
        return destination
    archive = SCRIPTS / "viewer" / "naiwa-mac-app.zip"
    if not archive.is_file():
        raise ValueError("The native Mac player is missing from this Skill installation")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".player-", dir=destination.parent) as tmp:
        subprocess.run(["/usr/bin/ditto", "-x", "-k", str(archive), tmp], check=True, capture_output=True)
        app = Path(tmp) / "Naiwa.app"
        subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(app)], check=True, capture_output=True)
        with (app / "Contents" / "Info.plist").open("rb") as stream:
            if plistlib.load(stream)["CFBundleIdentifier"] != BUNDLE_ID:
                raise ValueError("Unexpected native viewer identifier")
        app.rename(destination)
    return destination


def show(root, revision, app):
    info = wait_shown(root, revision, 1.3)
    if info:
        return info
    if app is None and root == DEFAULT_ROOT:
        result = subprocess.run(["/usr/bin/open", "-b", BUNDLE_ID], capture_output=True)
        if result.returncode == 0:
            info = wait_shown(root, revision, 4.0)
            if info:
                return info
    player = app or installed_player(root)
    result = subprocess.run(["/usr/bin/open", "-a", str(player), "--args", "--wardrobe-root", str(root)],
                            capture_output=True, text=True)
    if result.returncode:
        raise ValueError(result.stderr.strip() or "macOS could not open the desktop pet")
    return wait_shown(root, revision, 12)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", type=Path, required=True)
    parser.add_argument("--name", default="奶蛙")
    parser.add_argument("--export", type=Path, help="Save a single .naiwa file for an existing Mac pet")
    parser.add_argument("--root", type=Path, default=DEFAULT_ROOT, help="Live wardrobe storage")
    parser.add_argument("--app", type=Path, help="Use this installed viewer if the pet is closed")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--frames", type=Path, help="Use a complete existing sequence of matching laugh frames")
    mode.add_argument("--static", action="store_true", help="Explicitly export a static custom pose")
    args = parser.parse_args()
    if not args.export and sys.platform != "darwin":
        parser.error("To update a Mac from a remote task, use --export and send the .naiwa file")
    if args.export and args.export.suffix.lower() != ".naiwa":
        parser.error("Use the .naiwa extension for a wearable outfit")
    try:
        revision, count, data = outfit(args.image, args.name, args.frames, args.static)
        result = {"status": "exported", "name": args.name, "revision": revision, "frame_count": count}
        if args.export:
            dest = args.export.expanduser().resolve()
            atomic_write(dest, data)
            result["outfit_file"] = str(dest)
        else:
            root = args.root.expanduser().resolve()
            with writer_lock(root):
                current = root / "current.naiwa"
                atomic_write(current, data)
                result.update(status="unconfirmed", outfit_file=str(current))
                try:
                    report = show(root, revision, args.app.expanduser().resolve() if args.app else None)
                    if report:
                        result.update(status="visible", pid=report["pid"], window_number=report["window_number"])
                except (OSError, ValueError, subprocess.SubprocessError) as exc:
                    result["error"] = str(exc)
        print(json.dumps(result, ensure_ascii=True))
        return 2 if result["status"] == "unconfirmed" else 0
    except (ValueError, OSError, ImportError, Image.DecompressionBombError) as exc:
        parser.exit(1, f"Cannot prepare this outfit: {exc}\n")


if __name__ == "__main__":
    sys.exit(main())
