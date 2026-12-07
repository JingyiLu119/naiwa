#!/usr/bin/env python3
"""Prepare an encrypted snapshot for a host with GitHub connector write access."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import tempfile

import wardrobe_sync as sync

PREFIX = "naiwa-cipher-"
SLICE = 9216  # divisible by three so independently encoded slices concatenate
BLOB_PATH = re.compile(r"inbox/[0-9a-f]{32}/(?:index\.bin|[0-9a-f]{32}/[0-9]{4}\.bin)")
GIT_SHA = re.compile(r"[0-9a-f]{40}")


def sha(value):
    if not GIT_SHA.fullmatch(value):
        raise ValueError("Expected an existing GitHub commit or tree")
    return value


def snapshot(pair, outfit):
    from wardrobe import read_outfit

    repository, channel, cipher = sync.load_pair(pair)
    data, doc = read_outfit(outfit)
    item = doc["revision"]
    with tempfile.TemporaryDirectory(prefix="naiwa-read-") as tmp:
        gitdir = Path(tmp)
        sync.configure_remote(gitdir, repository)
        head, prior = sync.fetch_base(gitdir, channel)
        exists = head is not None
        if exists:
            tree = sha(sync.git(gitdir, "rev-parse", f"{head}^{{tree}}").stdout.strip().decode("ascii"))
        else:
            # The connector requires a commit parent. Use HEAD only as parent and start with an empty tree.
            reply = sync.git(gitdir, "ls-remote", "--exit-code", "origin", "HEAD").stdout.split()
            if len(reply) != 2 or reply[1] != b"HEAD":
                raise ValueError("The paired public repository needs an initial commit")
            head, tree = reply[0].decode("ascii"), None
    result = {"repository": repository, "channel": channel, "branch": sync.BRANCH, "item": item,
              "head": sha(head), "tree": tree, "exists": exists}
    files = sync.encrypted_files(cipher, channel, item, data, prior)
    if not files:
        return dict(result, status="already_queued")
    directory = Path(tempfile.mkdtemp(prefix=PREFIX))
    try:
        entries = []
        for path, blob in files.items():
            if not BLOB_PATH.fullmatch(path):
                raise ValueError("Unexpected encrypted path")
            dest = directory / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(blob)
            oid = hashlib.sha1(f"blob {len(blob)}\0".encode("ascii") + blob).hexdigest()
            entries.append({"path": path, "bytes": len(blob), "sha": oid})
        return dict(result, status="prepared", directory=str(directory), entries=entries)
    except BaseException:
        shutil.rmtree(directory)
        raise


def private_stage(path):
    base = Path(tempfile.gettempdir()).resolve()
    if (path.parent.resolve() != base or not re.fullmatch(PREFIX + r"[a-z0-9_]{8}", path.name)
            or path.is_symlink() or not path.is_dir()):
        raise ValueError("Unrecognized ciphertext staging directory")
    if os.name == "posix" and (path.stat().st_uid != os.getuid() or path.stat().st_mode & 0o077):
        raise ValueError("Insecure ciphertext staging directory")
    return path.resolve()


def read_slice(directory, relative_path, offset):
    if not BLOB_PATH.fullmatch(relative_path) or offset < 0 or offset % SLICE:
        raise ValueError("Invalid encrypted slice")
    path = directory / relative_path
    if path.resolve() != path or not path.is_file():
        raise ValueError("Expected a regular staged ciphertext file")
    length = path.stat().st_size
    limit = sync.MAX_INDEX if path.name == "index.bin" else sync.PART_SIZE
    if not 0 <= offset < length <= limit:
        raise ValueError("Invalid encrypted slice size")
    with path.open("rb") as stream:
        stream.seek(offset)
        raw = stream.read(SLICE)
    return base64.b64encode(raw).decode("ascii")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    stage = commands.add_parser("stage")
    stage.add_argument("--pair", required=True, type=Path)
    stage.add_argument("--outfit", required=True, type=Path)
    read = commands.add_parser("read")
    read.add_argument("--path", required=True)
    read.add_argument("--offset", required=True, type=int)
    clean = commands.add_parser("clean")
    for cmd in (read, clean):
        cmd.add_argument("--directory", required=True, type=Path)
    args = parser.parse_args()
    if args.command == "stage":
        print(json.dumps(snapshot(args.pair, args.outfit), separators=(",", ":")))
        return
    directory = private_stage(args.directory)
    if args.command == "read":
        print(read_slice(directory, args.path, args.offset))
    else:
        shutil.rmtree(directory)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, ImportError, sync.subprocess.TimeoutExpired) as exc:
        raise SystemExit(f"Wardrobe connector staging failed: {exc}")
