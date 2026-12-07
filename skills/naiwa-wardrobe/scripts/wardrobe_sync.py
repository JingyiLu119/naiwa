#!/usr/bin/env python3
"""Send a finished outfit to one paired wardrobe through an encrypted Git branch."""
import argparse
import base64
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import tempfile
import time

BRANCH = "naiwa-inbox"
REF = f"refs/heads/{BRANCH}"
PART_SIZE = 393216
MAX_INDEX = 2 * 1024 * 1024
MAX_ITEMS = 10000
MAX_MESSAGE = 64 * 1024 * 1024 + 28
ID = re.compile(r"[0-9a-f]{32}")
REPOSITORY = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}")


def validate_repository(value):
    if not isinstance(value, str) or not REPOSITORY.fullmatch(value) or value.split("/")[1] in {".", ".."}:
        raise ValueError("Use a GitHub repository in owner/name form")
    return value


def bounded_read(path, maximum):
    with path.open("rb") as stream:
        data = stream.read(maximum + 1)
    if len(data) > maximum:
        raise ValueError(f"File exceeds the size limit: {path.name}")
    return data


def create_pair(repository, destination):
    validate_repository(repository)
    private = {"format": "naiwa.pair.v1", "repository": repository, "channel": secrets.token_hex(16),
               "key": base64.b64encode(secrets.token_bytes(32)).decode("ascii")}
    encoded = (json.dumps(private, indent=2) + "\n").encode("utf-8")
    destination.parent.mkdir(parents=True, exist_ok=True)
    # Do not replace an existing pairing or inherit permissive umask settings.
    with open(destination, "xb", opener=lambda path, flags: os.open(path, flags, 0o600)) as f:
        f.write(encoded)
    return {"status": "pair_created", "pair_file": str(destination.resolve()), "repository": repository,
            "channel": private["channel"]}


def load_pair(path):
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    doc = json.loads(bounded_read(path, 8192))
    if not isinstance(doc, dict) or doc.get("format") != "naiwa.pair.v1":
        raise ValueError("Invalid wardrobe pairing file")
    repository = validate_repository(doc.get("repository"))
    channel = doc.get("channel")
    if not isinstance(channel, str) or not ID.fullmatch(channel) or not isinstance(doc.get("key"), str):
        raise ValueError("Invalid wardrobe channel or key")
    key = base64.b64decode(doc["key"], validate=True)
    if len(key) != 32:
        raise ValueError("The pairing requires a 256-bit key")
    return repository, channel, AESGCM(key)


def seal(cipher, channel, label, data):
    nonce = secrets.token_bytes(12)
    aad = f"naiwa-sync-v1/{channel}/{label}".encode("ascii")
    return nonce + cipher.encrypt(nonce, data, aad)


def decode_index(cipher, channel, envelope):
    from cryptography.exceptions import InvalidTag
    if not 28 <= len(envelope) <= MAX_INDEX:
        raise ValueError("The encrypted inbox index has an invalid size")
    try:
        plaintext = cipher.decrypt(envelope[:12], envelope[12:], f"naiwa-sync-v1/{channel}/index".encode("ascii"))
    except InvalidTag as exc:
        raise ValueError("The inbox index did not authenticate with this pairing") from exc
    index = json.loads(plaintext)
    if not isinstance(index, dict) or index.get("format") != "naiwa.index.v1":
        raise ValueError("Unrecognized inbox index")
    items = index.get("items")
    if not isinstance(items, list) or len(items) > MAX_ITEMS:
        raise ValueError("Invalid number of inbox entries")
    known = set()
    for item in items:
        if not isinstance(item, dict):
            raise ValueError("Invalid inbox entry")
        identity, size, parts = item.get("id"), item.get("bytes"), item.get("parts")
        if (not isinstance(identity, str) or not ID.fullmatch(identity) or identity in known
                or type(size) is not int or not 28 < size <= MAX_MESSAGE
                or type(parts) is not int or parts != (size + PART_SIZE - 1) // PART_SIZE):
            raise ValueError("Invalid or duplicate inbox entry")
        known.add(identity)
    return items


def encrypted_files(cipher, channel, identity, outfit, prior):
    items = decode_index(cipher, channel, prior) if prior is not None else []
    for item in items:
        if item["id"] == identity:
            if item["bytes"] != len(outfit) + 28:
                raise ValueError("A different file already uses this outfit revision")
            return {}
    if len(items) == MAX_ITEMS:
        raise ValueError("This inbox is full; create a new pairing")
    message = seal(cipher, channel, identity, outfit)
    prefix = f"inbox/{channel}/"
    files = {}
    for part, start in enumerate(range(0, len(message), PART_SIZE)):
        files[f"{prefix}{identity}/{part:04d}.bin"] = message[start:start + PART_SIZE]
    items.append({"id": identity, "bytes": len(message), "parts": len(files)})
    serialized = json.dumps({"format": "naiwa.index.v1", "items": items}, separators=(",", ":")).encode("utf-8")
    files[prefix + "index.bin"] = seal(cipher, channel, "index", serialized)
    if len(files[prefix + "index.bin"]) > MAX_INDEX:
        raise ValueError("This inbox index is full; create a new pairing")
    return files


def prepare(destination, files):
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.exists():
        raise ValueError("Choose a new staging directory")
    with tempfile.TemporaryDirectory(dir=destination.parent, prefix=".naiwa-seal-") as tmp:
        staged = Path(tmp) / "publish"
        staged.mkdir()
        for name, data in files.items():
            path = staged / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        staged.rename(destination)


def git(directory, *args, data=None, check=True):
    # The caller's Git credential helper and transport configuration remain usable.
    # The isolated bare repository has no work tree or user-installed hooks.
    env = {k: v for k, v in os.environ.items() if k not in (
        "GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_COMMON_DIR",
        "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES")}
    env["GIT_TERMINAL_PROMPT"] = "0"
    result = subprocess.run(["git", "-c", f"core.hooksPath={directory / 'disabled-hooks'}",
                             "-c", "user.name=Naiwa Wardrobe", "-c", "user.email=naiwa@users.noreply.github.com",
                             "-c", "commit.gpgSign=false", *args], cwd=directory, env=env, input=data,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=180)
    if check and result.returncode:
        raise ValueError(f"Git {args[0]} failed; check repository access and Git credentials")
    return result


def remote_tip(directory):
    result = git(directory, "ls-remote", "--exit-code", "--heads", "origin", REF, check=False)
    if result.returncode == 2:
        return None
    if result.returncode != 0:
        raise ValueError("Cannot read the paired GitHub repository with the current Git credentials")
    return result.stdout.split()[0].decode("ascii")


def fetch_base(directory, channel):
    prior = None
    if remote_tip(directory) is None:
        git(directory, "read-tree", "--empty")
        return None, prior
    # Load trees without downloading previous clothes. The single index blob is fetched on demand.
    git(directory, "fetch", "--quiet", "--no-tags", "--depth=1", "--filter=blob:none", "origin", REF)
    base = git(directory, "rev-parse", "FETCH_HEAD").stdout.strip().decode("ascii")
    git(directory, "read-tree", base)
    listing = git(directory, "ls-tree", "-z", base, "--", f"inbox/{channel}/index.bin").stdout
    if listing:
        mode, kind, oid = listing.split(b"\t", 1)[0].decode("ascii").split()
        if mode != "100644" or kind != "blob" or int(git(directory, "cat-file", "-s", oid).stdout) > MAX_INDEX:
            raise ValueError("The existing inbox index is not a regular bounded blob")
        prior = git(directory, "cat-file", "blob", oid).stdout
    return base, prior


def commit_files(directory, parent, files):
    for path, payload in files.items():
        oid = git(directory, "hash-object", "-w", "--stdin", data=payload).stdout.strip().decode("ascii")
        git(directory, "update-index", "--add", "--cacheinfo", "100644", oid, path)
    tree = git(directory, "write-tree").stdout.strip().decode("ascii")
    parents = ["-p", parent] if parent else []
    return git(directory, "commit-tree", tree, *parents, "-m", "Deliver an encrypted wardrobe item").stdout.strip().decode("ascii")


def configure_remote(directory, repository):
    git(directory, "init", "--quiet", "--bare")
    git(directory, "remote", "add", "origin", f"https://github.com/{repository}.git")
    git(directory, "config", "remote.origin.promisor", "true")
    git(directory, "config", "remote.origin.partialclonefilter", "blob:none")


def publish(repository, channel, cipher, identity, outfit):
    with tempfile.TemporaryDirectory(prefix="naiwa-publish-") as tmp:
        directory = Path(tmp)
        configure_remote(directory, repository)
        for attempt in range(4):
            base, prior = fetch_base(directory, channel)
            files = encrypted_files(cipher, channel, identity, outfit, prior)
            if not files:
                return "already_queued", base
            commit = commit_files(directory, base, files)
            result = git(directory, "push", "--quiet", "origin", f"{commit}:{REF}", check=False)
            if result.returncode == 0:
                return "queued", commit
            # A lost response may have committed, or another sender may have won.
            if remote_tip(directory) == base:
                raise ValueError("GitHub did not accept the encrypted delivery; check branch write permissions")
            time.sleep(.2 * (attempt + 1))
        base, prior = fetch_base(directory, channel)
        if not encrypted_files(cipher, channel, identity, outfit, prior):
            return "already_queued", base
        raise ValueError("The inbox kept changing; retry the same outfit")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    pair = commands.add_parser("pair", help="Create a private per-user pairing file")
    pair.add_argument("--repository", required=True)
    pair.add_argument("--output", required=True, type=Path)
    stage = commands.add_parser("prepare", help="Prepare only encrypted blobs for an atomic connector upload")
    stage.add_argument("--output-dir", type=Path, required=True)
    stage.add_argument("--previous-index", type=Path, help="Latest encrypted index from this channel")
    send = commands.add_parser("publish", help="Append an encrypted outfit with existing GitHub write access")
    for command in (stage, send):
        command.add_argument("--pair", required=True, type=Path)
        command.add_argument("--outfit", required=True, type=Path)
    args = parser.parse_args()
    if args.command == "pair":
        return create_pair(args.repository, args.output)
    from wardrobe import read_outfit
    repository, channel, cipher = load_pair(args.pair)
    data, doc = read_outfit(args.outfit)
    identity = doc["revision"]
    result = {"repository": repository, "branch": BRANCH, "channel": channel, "item": identity}
    if args.command == "prepare":
        prior = bounded_read(args.previous_index, MAX_INDEX) if args.previous_index else None
        files = encrypted_files(cipher, channel, identity, data, prior)
        if files:
            prepare(args.output_dir, files)
        result.update(status="prepared" if files else "already_queued", output_dir=str(args.output_dir.resolve()),
                      files=list(files))
    else:
        status, commit = publish(repository, channel, cipher, identity, data)
        result.update(status=status, commit=commit)
    return result


if __name__ == "__main__":
    try:
        print(json.dumps(main(), ensure_ascii=True))
    except (OSError, ValueError, ImportError, subprocess.TimeoutExpired) as exc:
        raise SystemExit(f"Cannot prepare wardrobe sync: {exc}")
