#!/usr/bin/env python3
"""Update the current Mac desktop pet, or export just one portable .naiwa outfit."""
import argparse
from contextlib import contextmanager
import errno
import io
import json
import os
from pathlib import Path, PureWindowsPath
import plistlib
import stat
import subprocess
import sys
import tempfile
import time
import uuid

from PIL import Image

SCRIPTS = Path(__file__).resolve().parent
STARTER_DIR = SCRIPTS / "starter-outfits"
STARTER_FILES = ("blue-shirt.naiwa", "black-dress.naiwa", "nezha.naiwa")
DEFAULT_ROOT = Path.home() / "Library" / "Application Support" / "NaiwaWardrobe" / "Live"
BUNDLE_ID = "app.naiwawardrobe.live"
PLAYER_VERSION = 7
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
    return revision, len(frames), plistlib.dumps(doc, fmt=plistlib.FMT_BINARY, sort_keys=False), idle


def atomic_write(dest, data, *, replace=True):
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
        if replace:
            os.replace(stage, dest)
        else:
            try:
                if os.name == "nt":
                    # Windows rename publishes without replacing an existing destination.
                    os.rename(stage, dest)
                else:
                    os.link(stage, dest)
            except FileExistsError:
                return False
        return True
    finally:
        stage.unlink(missing_ok=True)


def collection_paths(root, name, revision):
    forbidden = '<>:"/\\|?*' if os.name == "nt" else "/\\:"
    clean = "".join("_" if ord(c) < 32 or ord(c) == 127 or c in forbidden else c for c in name)
    clean = clean.strip(" .").encode("utf-8")[:120].decode("utf-8", errors="ignore").strip(" .") or "奶蛙"
    if os.name == "nt":
        reserved = os.path.isreserved(clean) if hasattr(os.path, "isreserved") else PureWindowsPath(clean).is_reserved()
        if reserved:
            clean = "_" + clean
    folder = root / "Outfits"
    return folder / f"{clean}.naiwa", folder / f"{clean}-{revision}.naiwa"


def same_contents(path, data):
    try:
        info = path.lstat()
        if not stat.S_ISREG(info.st_mode) or getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT:
            return False
        flags = os.O_RDONLY | getattr(os, "O_BINARY", 0) | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
        fd = os.open(path, flags)
    except OSError as exc:
        if exc.errno in (errno.ENOENT, errno.ELOOP, errno.ENXIO, errno.ENODEV):
            return False
        raise
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_size != len(data):
            return False
        with os.fdopen(fd, "rb", closefd=False) as f:
            return f.read(len(data) + 1) == data
    finally:
        os.close(fd)


def save_if_available(path, data):
    if not os.path.lexists(path) and atomic_write(path, data, replace=False):
        return True
    return same_contents(path, data)


def collect(paths, data, idle):
    for path in paths:
        if save_if_available(path, data):
            break
    else:
        raise ValueError(f"A different outfit already uses this revision: {paths[-1].name}")

    # Publish the exact PNG carried by the outfit. On retry a complete document
    # may already exist even when its preview has not been written yet.
    preview = path.with_suffix(".png")
    suffix = 0
    while not save_if_available(preview, idle):
        name = f"{path.name}.png" if suffix == 0 else f"{path.name}.{suffix}.png"
        preview = path.with_name(name)
        suffix += 1
    return path, preview


def read_outfit(path):
    with path.open("rb") as f:
        data = f.read(MAX_DOCUMENT + 1)
    if len(data) > MAX_DOCUMENT or not data.startswith(b"bplist00"):
        raise ValueError("Choose a complete .naiwa outfit no larger than 64 MiB")
    try:
        doc = plistlib.loads(data)
        if not isinstance(doc, dict) or doc.get("format") != "naiwa.outfit.v1":
            raise ValueError("Unsupported .naiwa format")
        name, revision, frames = doc["name"], doc["revision"], doc["frames"]
        if (not isinstance(name, str) or not isinstance(revision, str) or len(revision) != 32 or
                any(c not in "0123456789abcdef" for c in revision)):
            raise ValueError("Invalid outfit name or revision")
        if not isinstance(frames, list) or len(frames) == 1 or len(frames) > MAX_FRAME_COUNT:
            raise ValueError("Invalid outfit animation sequence")
        size = None
        for sprite in [doc["idle"], *frames]:
            if not isinstance(sprite, bytes):
                raise ValueError("Invalid outfit sprite")
            with Image.open(io.BytesIO(sprite), formats=["PNG"]) as im:
                if max(im.size) > MAX_SIDE or im.n_frames != 1 or (size and im.size != size):
                    raise ValueError("The outfit contains oversized or inconsistent images")
                size = im.size
                im.load()
    except (TypeError, KeyError, IndexError, OverflowError, plistlib.InvalidFileException,
            OSError, SyntaxError, Image.DecompressionBombError) as exc:
        raise ValueError("Cannot read the outfit") from exc
    return data, doc


def seed_starters(root):
    # Commit the marker only after all three immutable outfits and their exact
    # PNGs are safely stored. A retry reuses any pairs already written.
    marker = root / ".starter-outfits-v1"
    if marker.is_file():
        return
    for filename in STARTER_FILES:
        data, doc = read_outfit(STARTER_DIR / filename)
        collect(collection_paths(root, doc["name"], doc["revision"]), data, doc["idle"])
    atomic_write(marker, b"1\n")


def preserve_previous(current):
    # Older players kept only current.naiwa. Migrate a valid document before it is replaced.
    try:
        data, doc = read_outfit(current)
    except (FileNotFoundError, ValueError):
        return
    collect(collection_paths(current.parent, doc["name"], doc["revision"]), data, doc["idle"])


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
                os.kill(info["pid"], 0)
                return info
        except (OSError, ValueError, TypeError, OverflowError):
            pass
        if time.monotonic() >= until:
            return None
        time.sleep(.08)


def check_player(app):
    if not (app / "Contents" / "MacOS" / "Naiwa").is_file():
        raise ValueError(f"The installed viewer is incomplete: {app}")
    with (app / "Contents" / "Info.plist").open("rb") as stream:
        meta = plistlib.load(stream)
    if meta.get("CFBundleIdentifier") != BUNDLE_ID or meta.get("CFBundleVersion") != str(PLAYER_VERSION):
        raise ValueError(f"Expected wardrobe player v{PLAYER_VERSION}: {app}")


def installed_player(root):
    destination = root.parent / f"Player-v{PLAYER_VERSION}" / "Naiwa.app"
    if destination.exists():
        check_player(destination)
        return destination
    archive = SCRIPTS / "viewer" / "naiwa-mac-app.zip"
    if not archive.is_file():
        raise ValueError("The native Mac player is missing from this Skill installation")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".player-", dir=destination.parent) as tmp:
        subprocess.run(["/usr/bin/ditto", "-x", "-k", str(archive), tmp], check=True, capture_output=True)
        app = Path(tmp) / "Naiwa.app"
        subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(app)], check=True, capture_output=True)
        check_player(app)
        app.rename(destination)
    return destination


def show(root, revision, app):
    info = wait_shown(root, revision, 1.3)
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
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--image", type=Path)
    source.add_argument("--wear", type=Path, help="Wear an existing .naiwa document")
    source.add_argument("--start", action="store_true", help="Open the wardrobe wearing the last or initial outfit")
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
    if not args.image and (args.export or args.frames or args.static):
        parser.error("--export, --frames and --static require --image")
    if args.export and args.export.suffix.lower() != ".naiwa":
        parser.error("Use the .naiwa extension for a wearable outfit")
    try:
        if args.image:
            revision, count, data, idle = outfit(args.image, args.name, args.frames, args.static)
            name = args.name
        if args.export:
            dest = args.export.expanduser().resolve()
            atomic_write(dest, data)
            result = {"status": "exported", "name": name, "revision": revision, "frame_count": count,
                      "outfit_file": str(dest)}
        else:
            root = args.root.expanduser().resolve()
            with writer_lock(root):
                current = root / "current.naiwa"
                if not args.start:
                    preserve_previous(current)
                seed_starters(root)
                if args.start and not current.exists():
                    # A Finder import can win first launch while the examples are copied.
                    atomic_write(current, (STARTER_DIR / STARTER_FILES[0]).read_bytes(), replace=False)
                if args.wear or args.start:
                    data, doc = read_outfit(args.wear or current)
                    name, revision, idle, count = doc["name"], doc["revision"], doc["idle"], len(doc["frames"])
                saved, preview = collect(collection_paths(root, name, revision), data, idle)
                if not args.start:
                    atomic_write(current, data)
                result = {"status": "unconfirmed", "name": name, "revision": revision, "frame_count": count,
                          "outfit_file": str(current), "collection_file": str(saved), "preview_file": str(preview)}
                try:
                    report = show(root, revision, args.app.expanduser().resolve() if args.app else None)
                    if report:
                        result.update(status="visible", pid=report["pid"], window_number=report["window_number"])
                        if report.get("player_version", 4) < PLAYER_VERSION:
                            result["upgrade_note"] = "当前穿搭和形象图已存入衣橱。退出旧版奶蛙，再打开新版播放器，即可连接对话衣橱。"
                            result["new_player"] = str(installed_player(root))
                except (OSError, ValueError, subprocess.SubprocessError) as exc:
                    result["error"] = str(exc)
        print(json.dumps(result, ensure_ascii=True))
        return 2 if result["status"] == "unconfirmed" else 0
    except (ValueError, OSError, ImportError, Image.DecompressionBombError) as exc:
        parser.exit(1, f"Cannot prepare this outfit: {exc}\n")


if __name__ == "__main__":
    sys.exit(main())
