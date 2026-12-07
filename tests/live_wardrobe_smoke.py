"""Exercise live outfit replacement and Finder outfit import on a disposable Mac desktop."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time

from PIL import Image

from make_hover_fixture import write_sprite

ROOT = Path(__file__).resolve().parents[1]
UPDATER = ROOT / "skills" / "naiwa-wardrobe" / "scripts" / "wardrobe.py"


def fixture(root, color):
    root.mkdir()
    idle = root / "outfit.png"
    frames = root / "frames"
    frames.mkdir()
    write_sprite(idle, body=color)
    for index in range(12):
        write_sprite(frames / f"laugh-{index:02d}.png", frame=index, body=color)
    return ["--name", root.name, "--image", str(idle), "--frames", str(frames)]


def run_updater(arguments, script=UPDATER):
    result = subprocess.run([sys.executable, str(script), *arguments], capture_output=True, text=True, timeout=60)
    if result.returncode:
        raise RuntimeError(f"wardrobe.py exited {result.returncode}\n{result.stdout}\n{result.stderr}")
    return json.loads(result.stdout)


def wait_json(path, check=lambda data: True, seconds=30):
    deadline = time.monotonic() + seconds
    last = None
    while time.monotonic() < deadline:
        try:
            last = json.loads(path.read_text())
            if last.get("status") == "failed":
                raise AssertionError(last)
            if check(last):
                return last
        except (FileNotFoundError, json.JSONDecodeError):
            pass
        time.sleep(.1)
    raise AssertionError(f"No matching acknowledgment from {path}: {last}")


def snapshot(path, color):
    document = plistlib.loads(path.read_bytes())
    assert document["format"] == "naiwa.outfit.v1"
    assert len(document["frames"]) == 12
    for blob in [document["idle"], *document["frames"]]:
        with Image.open(io.BytesIO(blob)) as pic:
            # All synthetic shirts extend across the center below the mouth.
            img = pic.convert("RGBA")
            assert img.getpixel((img.width // 2, img.height * 2 // 3)) == color
    return document["revision"]


def check_collection(root, expected):
    """Every complete saved revision should appear exactly once, as a selectable file."""
    actual = {}
    for path in (root / "Outfits").glob("*.naiwa"):
        data = path.read_bytes()
        revision = plistlib.loads(data)["revision"]
        assert revision not in actual, f"Duplicate outfit: {path}"
        assert data == expected.get(revision), f"Unexpected or altered outfit: {path}"
        preview = path.with_suffix(".png")
        assert preview.read_bytes() == plistlib.loads(data)["idle"], f"Missing or altered portrait for {path}"
        actual[revision] = path
    assert actual.keys() == expected.keys(), (actual, expected.keys())
    return actual


def app_files(app):
    state = {}
    for p in [app, *app.rglob("*")]:
        stat = p.stat()
        digest = hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else None
        state[str(p.relative_to(app))] = (stat.st_ino, stat.st_mtime_ns, stat.st_mode, digest)
    return state


def native_pids():
    output = subprocess.check_output(["/bin/ps", "-ww", "-axo", "pid=,comm="], text=True)
    result = set()
    for line in output.splitlines():
        fields = line.strip().split(None, 1)
        if len(fields) == 2 and Path(fields[1]).name == "Naiwa":
            result.add(int(fields[0]))
    return result


def test_starter_download(archive, work, outfit_sources):
    directory = work / "Standalone download"
    directory.mkdir()
    subprocess.run(["/usr/bin/ditto", "-x", "-k", str(archive), str(directory)], check=True)
    app = directory / "Naiwa.app"
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    # People may move just the application to their Applications folder.
    moved = work / "Moved app" / "Naiwa.app"
    moved.parent.mkdir()
    app.rename(moved)
    root = work / "Starter wardrobe"
    current = root / "current.naiwa"
    expected = {plistlib.loads(data)["revision"]: data for data in outfit_sources.values()}
    for name in ("blue-shirt", "nezha", "black-dress"):
        if current.exists():
            current.write_bytes(outfit_sources[name])  # Simulate a previous session's choice.
        proof = work / ("starter-" + name + ".json")
        subprocess.run(["/usr/bin/open", "-n", "-W", str(moved), "--args", "--wardrobe-root", str(root),
                        "--smoke-proof", str(proof), "--quit-after-proof"], check=True, timeout=45)
        assert wait_json(proof)["status"] == "visible"
        assert current.read_bytes() == outfit_sources[name]
        check_collection(root, expected)
    print("Standalone Mac: three complete selectable starter outfits, blue default and previous outfit retained", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True, type=Path)
    parser.add_argument("--archive", required=True, type=Path, help="Actual neutral player ZIP from this CI run")
    parser.add_argument("--starter-archive", type=Path, help="Standalone Mac release with all three embedded outfits")
    opts = parser.parse_args()
    app = opts.app.resolve(strict=True)
    originals = app_files(app)
    work = Path(tempfile.mkdtemp(prefix="Naiwa Live Switch ", dir=os.environ.get("RUNNER_TEMP")))
    print("Test workspace:", work, flush=True)
    outfit_sources = {name: (UPDATER.parent / "starter-outfits" / (name + ".naiwa")).read_bytes()
                      for name in ("blue-shirt", "nezha", "black-dress")}
    expected_starters = {plistlib.loads(data)["revision"]: data for data in outfit_sources.values()}
    assert len(expected_starters) == 3
    if opts.starter_archive:
        test_starter_download(opts.starter_archive, work, outfit_sources)
    green = (0, 255, 0, 255)
    red = (255, 0, 0, 255)
    old = fixture(work / "Green", green)
    changed = fixture(work / "Red", red)
    live = work / "Wardrobe"
    live.mkdir()
    current = live / "current.naiwa"
    run_updater([*old, "--export", str(current)])
    first_revision = snapshot(current, green)
    # A v4 user can already have a current outfit. Preserve it and collect the
    # starter's outfits even when the user never opens those files individually.
    starter = work / "Unpacked starter"
    starter.mkdir()
    starter_app = starter / "Naiwa.app"
    subprocess.run(["/usr/bin/ditto", str(app), str(starter_app)], check=True)
    bundled = starter_app / "Contents" / "Resources" / "Outfits"
    bundled.mkdir(parents=True)
    sample = bundled / "Naiwa-Initial.naiwa"
    run_updater([*changed, "--export", str(sample)])
    sample_revision = snapshot(sample, red)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", str(starter_app)], check=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(starter_app)], check=True)
    # A moved or translocated app may have no sibling documents at all.
    bundled_live = work / "Embedded starter only"
    bundled_proof = work / "starter.json"
    subprocess.run(["/usr/bin/open", "-n", "-W", str(starter_app), "--args",
                    "--wardrobe-root", str(bundled_live), "--smoke-proof", str(bundled_proof),
                    "--quit-after-proof"], check=True, timeout=40)
    assert wait_json(bundled_proof)["status"] == "visible"
    assert snapshot(bundled_live / "current.naiwa", red) == sample_revision
    check_collection(bundled_live, {sample_revision: sample.read_bytes()})
    companion = starter / "Outfits"
    companion.mkdir()
    shutil.copyfile(sample, companion / "Same red shirt.naiwa")
    initial = starter / "Naiwa-Initial.naiwa"
    legacy = fixture(work / "Blue", (0, 0, 255, 255))
    seed = run_updater([*legacy, "--export", str(initial)])["revision"]
    expected = {first_revision: current.read_bytes(), sample_revision: sample.read_bytes(), seed: initial.read_bytes()}
    # An archived v5 document that is neither bundled nor current gains a portrait on upgrade.
    history = live / "Outfits"
    history.mkdir()
    older = fixture(work / "Older outfit", (30, 90, 190, 255))
    prior = history / "My renamed outfit.naiwa"
    prior_revision = run_updater([*older, "--export", str(prior)])["revision"]
    expected[prior_revision] = prior.read_bytes()
    proof = work / "live.json"
    log = work / "viewer.log"
    subprocess.run(["/usr/bin/open", "-n", "--stderr", str(log), str(starter_app), "--args",
                    "--wardrobe-root", str(live), "--smoke-wardrobe", str(proof),
                    "--quit-after-proof", "-AlwaysPlayBellyLaugh", "YES"], check=True)
    try:
        ready = wait_json(Path(str(proof) + ".ready"))
        pid, window = ready["pid"], ready["window_number"]
        assert ready["status"] == "wardrobe_ready" and ready["revision"] == first_revision, ready
        assert native_pids() == {pid}, "Expected only the initial app"
        check_collection(live, expected)
        update = run_updater([*changed, "--app", str(starter_app), "--root", str(live)])
        revision = snapshot(current, red)
        assert revision != first_revision and update["revision"] == revision, update
        assert update["status"] == "visible" and (update["pid"], update["window_number"]) == (pid, window), update
        witness = wait_json(proof)
        assert witness["status"] == "wardrobe_verified", witness
        assert (witness["pid"], witness["window_number"], witness["x"], witness["y"]) == (
            pid, window, ready["x"], ready["y"]), witness
        assert (witness["revision"], witness["previous_revision"]) == (revision, first_revision), witness
        assert all(witness[key] is True for key in (
            "same_pid", "same_window", "same_position", "idle_changed", "hover_changed")), witness
        assert witness["picker_visible"] is True and witness["picker_can_wear_png"] is True, witness
        assert Path(witness["picker_directory"]).samefile(live / "Outfits"), witness
        expected.update(expected_starters)
        expected[revision] = current.read_bytes()
        check_collection(live, expected)
        assert witness["frame_count"] == 12 and witness["distinct_frames"] >= 2, witness
        assert native_pids() <= {pid}, "The live updater opened a second app"
        print("Live outfit switch:", witness, flush=True)
        # The proof process exits after its witness. Exercise an ordinary cold start and Finder
        # document-open with the same production CLI on a separate, fresh wardrobe.
        deadline = time.monotonic() + 8
        while pid in native_pids() and time.monotonic() < deadline:
            time.sleep(.1)
        assert pid not in native_pids(), "The native smoke helper did not exit"
        # Stage the exact updater bytes with this build's signed player, as shipped in a skill.
        staged = work / "Installed skills" / "naiwa-wardrobe" / "scripts"
        (staged / "viewer").mkdir(parents=True)
        script = staged / "wardrobe.py"
        shutil.copytree(UPDATER.parent / "starter-outfits", staged / "starter-outfits")
        shutil.copyfile(UPDATER, script)
        shutil.copyfile(opts.archive, staged / "viewer" / "naiwa-mac-app.zip")
        assert script.read_bytes() == UPDATER.read_bytes()
        cold_home = work / "Fresh user data"
        cold = cold_home / "Live"
        with (app / "Contents" / "Info.plist").open("rb") as info:
            player_build = plistlib.load(info)["CFBundleVersion"]
        installed = cold_home / f"Player-v{player_build}" / "Naiwa.app"
        assert not cold_home.exists()
        started = run_updater([*old, "--root", str(cold)], script)
        cold_revision = snapshot(cold / "current.naiwa", green)
        cold_expected = {**expected_starters, cold_revision: (cold / "current.naiwa").read_bytes()}
        assert started["status"] == "visible" and started["revision"] == cold_revision, started
        assert native_pids() == {started["pid"]}, "Cold launch did not leave exactly one native app"
        assert list(cold_home.rglob("Naiwa.app")) == [installed]
        subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(installed)], check=True)
        installed_state = app_files(installed)
        again = run_updater([*changed, "--root", str(cold)], script)
        next_revision = snapshot(cold / "current.naiwa", red)
        cold_expected[next_revision] = (cold / "current.naiwa").read_bytes()
        saved = check_collection(cold, cold_expected)
        assert Path(again["preview_file"]).read_bytes() == plistlib.loads(cold_expected[next_revision])["idle"]
        assert again["status"] == "visible" and again["revision"] == next_revision != cold_revision, again
        assert (again["pid"], again["window_number"]) == (started["pid"], started["window_number"]), again
        assert app_files(installed) == installed_state, "The second update rewrote or replaced the installed player"
        assert native_pids() == {started["pid"]}, "The second update spawned an extra native app"
        document = work / "Green shirt.naiwa"
        run_updater([*old, "--export", str(document)], script)
        imported_revision = snapshot(document, green)
        subprocess.run(["/usr/bin/open", "-a", str(installed), str(document)], check=True)
        ack = wait_json(cold / "shown.json", lambda a: a.get("revision") == imported_revision)
        imported = snapshot(cold / "current.naiwa", green)
        assert ack["revision"] == imported, ack
        assert (ack["pid"], ack["window_number"]) == (started["pid"], started["window_number"]), ack
        cold_expected[imported] = document.read_bytes()
        check_collection(cold, cold_expected)
        # Reopen a file from inside the collection, then reimport an existing
        # external file. Neither action should create another history entry.
        for path, target in [(saved[next_revision].with_suffix(".png"), next_revision), (document, imported)]:
            subprocess.run(["/usr/bin/open", "-a", str(installed), str(path)], check=True)
            ack = wait_json(cold / "shown.json", lambda a: a.get("revision") == target)
            assert (ack["pid"], ack["window_number"]) == (started["pid"], started["window_number"])
            assert (cold / "current.naiwa").read_bytes() == cold_expected[target]
            check_collection(cold, cold_expected)
        assert native_pids() == {started["pid"]}, "Opening an outfit document started a second native app"
        assert list(cold_home.rglob("Naiwa.app")) == [installed]
        assert app_files(installed) == installed_state and app_files(app) == originals
        print("Cold installation, reuse, and Finder outfit import:", ack, flush=True)
    except Exception:
        if log.exists():
            print(log.read_text(errors="replace")[-4000:], file=sys.stderr)
        raise


if __name__ == "__main__":
    main()
