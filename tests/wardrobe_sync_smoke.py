"""Exercise encrypted wardrobe delivery with a signed Mac app and an entirely local inbox."""
import argparse
import json
import os
from pathlib import Path
import random
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time

from PIL import Image, ImageDraw

from live_wardrobe_smoke import UPDATER, check_collection, run_updater, wait_json


SENDER = UPDATER.with_name("wardrobe_sync.py")


def send_command(*args):
    subprocess.run([sys.executable, str(SENDER), *map(str, args)], check=True, timeout=60,
                   stdout=subprocess.DEVNULL)


def new_pair(path):
    send_command("pair", "--repository", "synthetic/fixture", "--output", path)
    return json.loads(path.read_text())["channel"]


def outfit(work, name, color, *, multipart=False):
    portrait = work / f"{name}.png"
    if multipart:
        size = (448, 448)
        # Incompressible synthetic pixels force the actual sender to split this message.
        image = Image.frombytes("RGB", size, random.Random(17).randbytes(size[0] * size[1] * 3)).convert("RGBA")
        ImageDraw.Draw(image).rectangle((0, 0, 8, 8), fill=(0, 0, 0, 0))
    else:
        image = Image.new("RGBA", (96, 128))
        ImageDraw.Draw(image).ellipse((20, 20, 75, 118), fill=color)
    image.save(portrait)
    document = work / f"{name}.naiwa"
    revision = run_updater(["--image", str(portrait), "--name", name, "--static", "--export", str(document)])["revision"]
    return document, revision


def queue(public, channel, pair, document, revision, *, damage=False):
    inbox = public / "inbox" / channel
    inbox.mkdir(parents=True, exist_ok=True)
    index = inbox / "index.bin"
    stage = public.parent / f"staged-{revision}"
    args = ["prepare", "--pair", pair, "--outfit", document, "--output-dir", stage]
    if index.exists():
        args.extend(["--previous-index", index])
    send_command(*args)
    prepared = stage / "inbox" / channel
    assert {path.name for path in prepared.iterdir()} == {revision, "index.bin"}
    parts = sorted((prepared / revision).iterdir())
    assert [p.name for p in parts] == [f"{n:04}.bin" for n in range(len(parts))] and parts
    assert sum(p.stat().st_size for p in parts) == document.stat().st_size + 12 + 16
    assert len(parts) == (document.stat().st_size + 28 + 393215) // 393216
    raw_key = json.loads(pair.read_text())["key"].encode()
    for path in [prepared / "index.bin", *parts]:
        payload = path.read_bytes()
        assert document.stem.encode() not in payload and raw_key not in payload
    target = inbox / revision
    os.rename(prepared / revision, target)
    tail = target / parts[-1].name
    original = tail.read_bytes()
    if damage:
        altered = bytearray(original)
        altered[-1] ^= 1
        tail.write_bytes(altered)
    os.replace(prepared / "index.bin", index)
    return tail, original


def queue_from_git(public, channel, pair, document):
    # Exercise the sender's Git path offline. Forbid all network transports, even
    # if the URL rewrite is broken, and start with an empty disposable repository.
    work = public.parent
    bare = work / "Fixture Git repository"
    env = dict(os.environ, GIT_ALLOW_PROTOCOL="file", GIT_CONFIG_COUNT="1",
               GIT_CONFIG_KEY_0=f"url.{bare.as_uri()}.insteadOf",
               GIT_CONFIG_VALUE_0="https://github.com/synthetic/fixture.git")
    subprocess.run(["git", "init", "-q", "--bare", str(bare)], env=env, check=True)
    subprocess.run([sys.executable, str(SENDER), "publish", "--pair", str(pair), "--outfit", str(document)],
                   env=env, check=True, stdout=subprocess.DEVNULL, timeout=45)
    checkout = work / "Fixture inbox branch"
    subprocess.run(["git", "clone", "-q", "--branch", "naiwa-inbox", str(bare), str(checkout)],
                   env=env, check=True)
    shutil.move(str(checkout / "inbox" / channel), str(public / "inbox" / channel))


def process_ids(app):
    binary = app / "Contents" / "MacOS" / "Naiwa"
    rows = subprocess.check_output(["/bin/ps", "-ww", "-axo", "pid=,comm="], text=True)
    result = set()
    for row in rows.splitlines():
        fields = row.strip().split(None, 1)
        if len(fields) == 2 and os.path.realpath(fields[1]) == str(binary.resolve()):
            result.add(int(fields[0]))
    return result


def stop(app):
    own = process_ids(app)
    for pid in own:
        os.kill(pid, signal.SIGTERM)
    deadline = time.monotonic() + 8
    while own & process_ids(app):
        if time.monotonic() > deadline:
            raise RuntimeError(f"Disposable Naiwa process did not terminate: {own}")
        time.sleep(.1)


def exercise(work, original_app):
    app = work / "Player" / "Naiwa.app"
    app.parent.mkdir()
    subprocess.run(["/usr/bin/ditto", str(original_app), str(app)], check=True)
    public = work / "Local fixture branch"
    live = work / "Disposable Mac account" / "Live"
    pair = work / "First.naiwapair"
    channel = new_pair(pair)
    blue, first = outfit(work, "synthetic-blue", "blue")
    red, second = outfit(work, "synthetic-red", "red")
    third_item, third = outfit(work, "synthetic-multipart", None, multipart=True)
    last_item, fourth = outfit(work, "synthetic-gold", "gold")
    # Both messages arrive while the Mac is offline, before it has any starter outfits.
    queue(public, channel, pair, blue, first)
    queue(public, channel, pair, red, second)
    expected = {first: blue.read_bytes(), second: red.read_bytes()}
    assert not live.exists()
    log = work / "viewer.log"

    def launch(*extra):
        subprocess.run(["/usr/bin/open", "-n", "--stderr", str(log), str(app), "--args",
                        "--wardrobe-root", str(live), "--smoke-inbox-root", str(public), *extra],
                       check=True, timeout=15)

    def visible(revision, *, previous_pid=None):
        ack = wait_json(live / "shown.json", lambda a: a.get("revision") == revision
                        and a.get("pid") != previous_pid)
        assert ack["window_number"] > 0 and ack["pid"] in process_ids(app), ack
        assert (live / "current.naiwa").read_bytes() == expected[revision]
        return ack

    try:
        launch("--smoke-pair", str(pair))
        active = visible(second)
        stored_pair = live / ".relay-pair.json"
        assert stat.S_IMODE(stored_pair.stat().st_mode) == 0o600
        assert json.loads(stored_pair.read_text()) == json.loads(pair.read_text())
        saved = check_collection(live, expected)
        subprocess.run(["/usr/bin/open", "-a", str(app), str(saved[first])], check=True, timeout=15)
        chosen = visible(first)
        assert chosen["pid"] == active["pid"] and chosen["window_number"] == active["window_number"]

        # An unchanged inbox on restart must respect the user's manual selection.
        stop(app)
        launch()
        restarted = visible(first, previous_pid=chosen["pid"])
        tail, authenticated = queue(public, channel, pair, third_item, third, damage=True)
        # The fixture poll runs every 0.5 s. Wait for an explicit rejection by the native receiver.
        deadline = time.monotonic() + 15
        while "奶蛙衣橱同步：" not in log.read_text(errors="replace"):
            if time.monotonic() >= deadline:
                raise AssertionError("Native receiver did not reject the altered ciphertext")
            time.sleep(.1)
        assert visible(first)["pid"] == restarted["pid"]
        check_collection(live, expected)

        restored = tail.with_suffix(".repair")
        restored.write_bytes(authenticated)
        os.replace(restored, tail)
        expected[third] = third_item.read_bytes()
        shown = visible(third)
        assert shown["pid"] == restarted["pid"] and shown["window_number"] == restarted["window_number"]
        check_collection(live, expected)

        # Actual Finder pairing document import on a running player selects another inbox.
        other_pair = work / "Second.naiwapair"
        other_channel = new_pair(other_pair)
        queue_from_git(public, other_channel, other_pair, last_item)
        expected[fourth] = last_item.read_bytes()
        subprocess.run(["/usr/bin/open", "-a", str(app), str(other_pair)], check=True, timeout=15)
        switched = visible(fourth)
        assert switched["pid"] == shown["pid"] and switched["window_number"] == shown["window_number"]
        check_collection(live, expected)
        assert len(process_ids(app)) == 1
        print("Verified offline catch-up, authenticated chunks, restart, Finder pairing, and wardrobe portraits.")
    except Exception:
        if log.exists():
            print(log.read_text(errors="replace")[-3500:], file=sys.stderr)
        raise
    finally:
        stop(app)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True)
    options = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="Naiwa sync ", dir=os.environ.get("RUNNER_TEMP")) as directory:
        exercise(Path(directory), options.app.resolve(strict=True))
