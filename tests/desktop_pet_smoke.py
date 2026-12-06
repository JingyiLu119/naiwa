"""Run on a disposable Mac/Windows desktop. The runner discards its test pet on exit."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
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
    output = work / "Desktop pets"
    folder = output / "Naiwa-Desktop-Pet"
    source = work / "pet input.png"
    blue = (31, 101, 189, 255)
    orange = (233, 123, 37, 255)

    make_pet(source, blue)
    first = run_cli(skill, source, output, platform, export_only=True)
    first_revision = verify(first, folder, platform, blue, "exported")
    assert not (folder / "shown.txt").exists(), "Plain export reported a shown revision"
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


if __name__ == "__main__":
    main()
