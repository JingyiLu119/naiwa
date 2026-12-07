"""Run on a disposable Mac/Windows desktop. The runner discards its test pet on exit."""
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
from uuid import UUID
from zipfile import ZipFile

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / "dist" / "naiwa-wardrobe-workbuddy.zip"
LAUNCHERS = {"macos": "Naiwa.app", "windows": "Start-Naiwa.cmd"}


def make_pet(path, color):
    with Image.new("RGBA", (144, 160)) as pet:
        ImageDraw.Draw(pet).ellipse((16, 12, 128, 148), fill=color)
        pet.save(path)


def run_cli(skill, source, destination, platform, export_only):
    if sys.platform == "darwin":
        command = ["/bin/bash", "scripts/runner-macos.sh", "desktop_pet.py"]
    elif sys.platform == "win32":
        command = ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass",
                   "-File", "scripts/runner-windows.ps1", "desktop_pet.py"]
    else:
        command = [sys.executable, "scripts/desktop_pet.py"]
    command.extend(["--image", str(source), "--output-root", str(destination)])
    if export_only:
        command.extend(["--platform", platform, "--no-launch"])
    result = subprocess.run(command, cwd=skill, capture_output=True, text=True, timeout=75)
    if result.returncode:
        folder = destination / "Naiwa-Desktop-Pet"
        details = "\n".join(p.name + ": " + p.read_text(encoding="utf-8-sig", errors="replace")[-3500:]
                            for p in folder.glob("viewer*") if p.suffix in (".txt", ".log"))
        raise RuntimeError(f"CLI exit {result.returncode}\n{result.stdout}\n{result.stderr}\n{details}")
    try:
        return json.loads(result.stdout)
    except ValueError as exc:
        raise AssertionError(f"CLI did not return JSON:\n{result.stdout}\n{result.stderr}") from exc


def verify(result, folder, platform, color, expected_status):
    assert result.get("status") == expected_status, result
    assert result["platform"] == platform, result
    assert Path(result["directory"]).resolve() == folder.resolve(), result
    launcher = Path(result["launcher"])
    assert launcher.resolve() == (folder / LAUNCHERS[platform]).resolve() and launcher.exists(), result
    revision = result["revision"]
    UUID(revision)
    assert (folder / "revision.txt").read_text(encoding="utf-8-sig").strip() == revision, result
    if expected_status == "visible":
        assert (folder / "shown.txt").read_text(encoding="utf-8-sig").strip() == revision, result
    with Image.open(folder / "pet.png") as decoded:
        pet = decoded.convert("RGBA")
        assert pet.getpixel((pet.width // 2, pet.height // 2)) == color, result
        assert pet.getchannel("A").getextrema() == (0, 255), result
    return revision


def render_shirts(skill, work):
    # Two separate conversations, each with a source photo and a fresh work folder.
    # These are the measured landmarks of the public example shirt.
    layout = {"source": {"panel": {
        "top_left": [.30, .193], "neck_left": [.383, .160], "neck_dip": [.50, .233],
        "neck_right": [.607, .160], "top_right": [.705, .191], "side_right": [.705, .402],
        "hem_right": [.70, .828], "hem_center": [.50, .833], "hem_left": [.298, .835],
        "side_left": [.30, .402]}, "sleeve": [[.11, .288], [.288, .193], [.29, .372], [.169, .433]]}}
    portraits = []
    for index in range(2):
        task = work / f"Outfit conversation {index + 1}"
        task.mkdir()
        with Image.open(ROOT / "examples" / "blue-shirt.jpg") as photo:
            shirt = photo.convert("RGB")
            if index == 1:
                r, g, b = shirt.split()
                shirt = Image.merge("RGB", (b, g, r))
            shirt.save(task / "garment.png")
        (task / "landmarks.json").write_text(json.dumps(layout))
        # Real renderer and packaged character, starting from the garment attachment.
        subprocess.run([sys.executable, str(skill / "scripts" / "dress.py"), "--garment", "garment.png",
                        "--layout", "landmarks.json", "--output", "try-on.png"], cwd=task,
                       check=True, capture_output=True, text=True, timeout=90)
        portraits.append(task / "try-on.png")
    return portraits


def packaged_starters(skill):
    relative = Path("scripts") / "starter-outfits"
    expected = {"blue-shirt", "black-dress", "nezha"}
    files = sorted((skill / relative).glob("*.naiwa"))
    assert {p.stem for p in files} == expected, files
    starters = {}
    for source in files:
        data = source.read_bytes()
        assert data == (ROOT / "skills" / "naiwa-wardrobe" / relative / source.name).read_bytes()
        outfit = plistlib.loads(data)
        assert outfit["format"] == "naiwa.outfit.v1" and len(set(outfit["frames"])) >= 2
        starters[source.stem] = (outfit["name"], outfit["revision"], data, outfit["idle"])
    assert len({value[1] for value in starters.values()}) == len(expected)
    return starters


def start_wardrobe(skill, profile):
    mac = sys.platform == "darwin"
    script = "wardrobe.py" if mac else "desktop_pet.py"
    env = {**os.environ, ("HOME" if mac else "LOCALAPPDATA"): str(profile)}
    run = subprocess.run([sys.executable, str(skill / "scripts" / script), "--start"], env=env,
                         capture_output=True, text=True, timeout=90)
    if run.returncode:
        raise RuntimeError(f"Could not open starter wardrobe: {run.stdout}\n{run.stderr}")
    response = json.loads(run.stdout)
    assert response["status"] == "visible", response
    return response


def check_gallery(gallery, pairs, starters):
    documents = set(gallery.glob("*.naiwa"))
    pictures = set(gallery.glob("*.png"))
    for name, _, data, idle in starters.values():
        document = gallery / (name + ".naiwa")
        picture = document.with_suffix(".png")
        assert document.read_bytes() == data and picture.read_bytes() == idle, document
        documents.remove(document)
        pictures.remove(picture)
    assert documents == {item[0] for item in pairs}, (documents, pairs)
    assert pictures == {item[1] for item in pairs}, (pictures, pairs)
    for document, picture, source, revision in pairs:
        outfit = plistlib.loads(document.read_bytes())
        assert outfit["format"] == "naiwa.outfit.v1" and outfit["revision"] == revision
        assert picture.read_bytes() == outfit["idle"] == source.read_bytes()
        assert len(outfit["frames"]) == 16


def check_worn_outfit(live, source, response, red_shirt):
    assert response["status"] == "visible" and response["frame_count"] == 16, response
    saved = plistlib.loads((live / "current.naiwa").read_bytes())
    assert saved["format"] == "naiwa.outfit.v1" and saved["revision"] == response["revision"]
    assert len(saved["frames"]) == 16
    with Image.open(source) as expected, Image.open(io.BytesIO(saved["idle"])) as actual:
        assert expected.size == actual.size == (518, 846)
        assert expected.convert("RGBA").tobytes() == actual.convert("RGBA").tobytes()
    unique = set()
    for frame in saved["frames"]:
        with Image.open(io.BytesIO(frame)) as decoded:
            pixels = decoded.convert("RGBA")
            assert pixels.size == (518, 846)
            red, _, blue, alpha = pixels.getpixel((250, 450))
            assert alpha > 200 and ((red > blue + 25) if red_shirt else (blue > red + 25))
            unique.add(hashlib.sha256(pixels.tobytes()).digest())
    assert len(unique) >= 2, "Sixteen still copies would not be a laugh"
    ack = json.loads((live / "shown.json").read_text())
    assert (ack["revision"], ack["pid"], ack["window_number"]) == (
        response["revision"], response["pid"], response["window_number"]), ack


def apply_garment(skill, task, profile):
    if sys.platform == "darwin":
        launcher = ["/bin/bash", str(skill / "scripts" / "runner-macos.sh")]
        env = {**os.environ, "HOME": str(profile)}
    else:
        launcher = ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass",
                    "-File", str(skill / "scripts" / "runner-windows.ps1")]
        env = {**os.environ, "LOCALAPPDATA": str(profile)}
    result = subprocess.run(
        [*launcher, "dress.py", "--garment", "garment.png", "--layout", "landmarks.json", "--name", "My outfit"],
        cwd=task, env=env, capture_output=True, text=True, timeout=120)
    if result.returncode:
        raise RuntimeError(f"Packaged one-photo try-on failed: {result.stdout}\n{result.stderr}")
    assert not (task / "Outfits").exists()
    return json.loads(result.stdout)


def check_packaged_mac_wardrobe(skill, work, portraits, player_version, starters):
    from live_wardrobe_smoke import app_files, native_pids

    profile = work / "Fresh wardrobe user"
    home = profile / "Library" / "Application Support" / "NaiwaWardrobe"
    live = home / "Live"
    installed = home / f"Player-v{player_version}" / "Naiwa.app"
    assert not home.exists()
    assert start_wardrobe(skill, profile)["revision"] == starters["blue-shirt"][1]
    assert (live / "current.naiwa").read_bytes() == starters["blue-shirt"][2]
    check_gallery(live / "Outfits", [], starters)
    pairs = []
    identity = previous = bundle = None
    for index, source in enumerate(portraits):
        warm = bool(index)
        if player_version >= 6:
            response = apply_garment(skill, source.parent, profile)
        else:
            result = subprocess.run(
                ["/bin/bash", str(skill / "scripts" / "runner-macos.sh"), "wardrobe.py", "--image", str(source),
                 "--name", "My outfit", "--root", str(live)], cwd=source.parent,
                capture_output=True, text=True, timeout=120)
            if result.returncode:
                raise RuntimeError(f"Packaged wardrobe failed: {result.stdout}\n{result.stderr}")
            response = json.loads(result.stdout)
        check_worn_outfit(live, source, response, red_shirt=warm)
        if player_version >= 6:
            pairs.append((Path(response["collection_file"]), Path(response["preview_file"]), source, response["revision"]))
            check_gallery(live / "Outfits", pairs, starters)
        assert list(home.rglob("Naiwa.app")) == [installed]
        assert native_pids() == {response["pid"]}
        if warm:
            assert (response["pid"], response["window_number"]) == identity
            assert response["revision"] != previous
            assert app_files(installed) == bundle, "Changing outfits modified or replaced the installed app"
        else:
            subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(installed)], check=True)
            identity = (response["pid"], response["window_number"])
            previous = response["revision"]
            bundle = app_files(installed)
        print("Packaged Mac wardrobe:", response, flush=True)
    assert start_wardrobe(skill, profile)["revision"] == response["revision"]
    check_gallery(live / "Outfits", pairs, starters)


def check_packaged_windows_wardrobe(skill, work, portraits, starters):
    # Set only this child's Windows profile path. Each invocation has a different cwd.
    profile = work / "Friend local app data"
    gallery = profile / "NaiwaWardrobe" / "Outfits"
    initial = start_wardrobe(skill, profile)
    folder = Path(initial["directory"])
    assert initial["revision"] == starters["blue-shirt"][1]
    assert (folder / "shown.txt").read_text(encoding="utf-8-sig").strip() == initial["revision"]
    assert start_wardrobe(skill, profile)["revision"] == initial["revision"]
    check_gallery(gallery, [], starters)
    pairs = []
    for source in portraits:
        response = apply_garment(skill, source.parent, profile)
        assert response["status"] == "visible" and response["frame_count"] == 16, response
        assert Path(response["directory"]).parent == gallery.parent
        ack = Path(response["directory"]) / "shown.txt"
        assert ack.read_text(encoding="utf-8-sig").strip() == response["revision"]
        pairs.append((Path(response["collection_file"]), Path(response["preview_file"]), source, response["revision"]))
        check_gallery(gallery, pairs, starters)
        print("Packaged Windows wardrobe:", response, flush=True)

    # Exercise the same callback as choosing the first PNG from the live WPF menu.
    folder = Path(response["directory"])
    menu = subprocess.run(
        ["powershell.exe", "-NoProfile", "-STA", "-ExecutionPolicy", "Bypass", "-File",
         str(folder / "windows-pet.ps1"), "-WearPreview", str(pairs[0][1])],
        capture_output=True, text=True, check=True, timeout=30)
    picked = menu.stdout.strip()
    UUID(picked)
    choice = json.loads((folder / "gallery-choice.json").read_text(encoding="utf-8-sig"))
    assert choice == {"Base": pairs[1][3], "Token": picked, "File": pairs[0][1].name}, choice
    deadline = time.monotonic() + 12
    while ack.read_text(encoding="utf-8-sig").strip() != picked:
        if time.monotonic() >= deadline:
            raise AssertionError("The visible WPF window did not acknowledge the chosen gallery PNG")
        time.sleep(.1)
    assert start_wardrobe(skill, profile)["revision"] == picked
    check_gallery(gallery, pairs, starters)

    # Recreate a pre-starter Windows installation, including its last WPF menu
    # selection. Its first --start after an upgrade must add samples but keep
    # the two user outfits and the selection chosen before the upgrade.
    legacy_profile = work / "Existing Windows profile"
    legacy_root = legacy_profile / "NaiwaWardrobe"
    legacy_folder = legacy_root / folder.name
    legacy_folder.mkdir(parents=True)
    for filename in (".naiwa-desktop-v1", "pet.png", "revision.txt", "gallery-choice.json"):
        shutil.copy2(folder / filename, legacy_folder / filename)
    legacy_gallery = legacy_root / "Outfits"
    legacy_gallery.mkdir()
    legacy_pairs = []
    for document, picture, source, revision in pairs:
        old_doc = legacy_gallery / document.name
        old_picture = legacy_gallery / picture.name
        shutil.copy2(document, old_doc)
        shutil.copy2(picture, old_picture)
        legacy_pairs.append((old_doc, old_picture, source, revision))
    assert start_wardrobe(skill, legacy_profile)["revision"] == picked
    assert (legacy_folder / "shown.txt").read_text(encoding="utf-8-sig").strip() == picked
    check_gallery(legacy_gallery, legacy_pairs, starters)

    # A subsequent request for the second .naiwa supersedes the menu choice
    # and wears the stored outfit without producing another copy in the gallery.
    again = subprocess.run(
        ["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
         str(skill / "scripts" / "runner-windows.ps1"), "desktop_pet.py", "--wear", str(pairs[1][0])],
        env={**os.environ, "LOCALAPPDATA": str(profile)}, capture_output=True, text=True, check=True, timeout=90)
    restored = json.loads(again.stdout)
    assert restored["status"] == "visible" and restored["outfit_revision"] == pairs[1][3], restored
    assert ack.read_text(encoding="utf-8-sig").strip() == restored["revision"] != picked
    check_gallery(gallery, pairs, starters)

    # Sharing the same installed Skill with a fresh account must start a private closet.
    other_profile = work / "Another friend"
    source = portraits[0]
    response = apply_garment(skill, source.parent, other_profile)
    other_gallery = other_profile / "NaiwaWardrobe" / "Outfits"
    assert response["status"] == "visible" and response["revision"] not in {item[3] for item in pairs}
    check_gallery(other_gallery, [(Path(response["collection_file"]), Path(response["preview_file"]),
                                  source, response["revision"])], starters)
    check_gallery(gallery, pairs, starters)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--export-only", choices=LAUNCHERS, metavar="PLATFORM",
                        help="Check only portable packaging on a host without a window server.")
    options = parser.parse_args()
    platform = options.export_only or {"darwin": "macos", "win32": "windows"}.get(sys.platform)
    if not platform:
        parser.error("Use a Mac/Windows desktop, or specify --export-only macos|windows.")
    work = Path(tempfile.mkdtemp(prefix="naiwa smoke ", dir=os.environ.get("RUNNER_TEMP")))
    print(f"Test files: {work}", flush=True)
    with ZipFile(PACKAGE) as bundle:
        bundle.extractall(work / "Installed skills")
    skill = work / "Installed skills" / "naiwa-wardrobe"
    starters = packaged_starters(skill)
    output = work / "Desktop pets"
    folder = output / "Naiwa-Desktop-Pet"
    source = work / "pet input.png"
    blue = (31, 101, 189, 255)
    orange = (233, 123, 37, 255)

    make_pet(source, blue)
    first = run_cli(skill, source, output, platform, export_only=True)
    first_revision = verify(first, folder, platform, blue, "exported")
    assert not (folder / "shown.txt").exists(), "Plain export reported a shown revision"
    assert not (output / "Outfits").exists(), "Portable export wrote to a live wardrobe"
    if platform == "windows":
        check_gallery(folder / "Outfits", [], starters)
        assert "-Portable" in Path(first["launcher"]).read_text(encoding="ascii")
    if options.export_only:
        print(f"Export succeeded on {platform}")
        return

    initial = run_cli(skill, source, output, platform, export_only=False)
    visible_revision = verify(initial, folder, platform, blue, "visible")
    assert visible_revision != first_revision, "Launch reused the export revision"
    make_pet(source, orange)
    changed = run_cli(skill, source, output, platform, export_only=False)
    updated_revision = verify(changed, folder, platform, orange, "visible")
    assert updated_revision != visible_revision, "Second launch reused the previous visible acknowledgment"
    print(f"{platform}: initial display and outfit switch both acknowledged")
    with ZipFile(skill / "scripts" / "viewer" / "naiwa-mac-app.zip") as player:
        version = int(plistlib.loads(player.read("Naiwa.app/Contents/Info.plist"))["CFBundleVersion"])
    if sys.platform == "darwin":
        check_packaged_mac_wardrobe(skill, work, render_shirts(skill, work), version, starters)
    elif sys.platform == "win32" and version >= 6:
        check_packaged_windows_wardrobe(skill, work, render_shirts(skill, work), starters)


if __name__ == "__main__":
    main()
