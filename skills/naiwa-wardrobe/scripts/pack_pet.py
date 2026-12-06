#!/usr/bin/env python3
"""Pack a transparent character into a Codex pet with whole-sprite motions."""

import argparse
import json
import re
import shutil
import uuid
from pathlib import Path

from PIL import Image, ImageOps


CELL_WIDTH, CELL_HEIGHT = 192, 208
COLUMNS = 8

# Each row specifies the motion at its peak and the strength in each used cell.
# Peak values are (horizontal shift, vertical shift, % width, % height, tilt).
# Directional rows shuffle without mirroring the profile or the outfit's print.
ROWS = (
    ("idle",          (0,  0, -0.8,  1.8,  0),   (0, .35, .75, 1, .65, .20)),
    ("running-right", (7, -3,  1.0, -2.0, -3),   (0, .5, 1, .75, .2, -.45, -.75, -.35)),
    ("running-left",  (-7,-3,  1.0, -2.0,  3),   (0, .5, 1, .75, .2, -.45, -.75, -.35)),
    ("waving",        (2, -1,  0.0,  0.0,  5),   (0, 1, -.7, .2)),
    ("jumping",       (0,-15, -2.0,  2.0,  0),   (-.15, .5, 1, .55, 0)),
    ("failed",        (1,  1,  2.0, -5.0, -3),   (0, .45, .9, 1, .85, .65, .45, .15)),
    ("waiting",       (1, -2, -1.0,  1.0, -3),   (0, .4, .9, 1, .65, .15)),
    ("running",       (0, -3,  1.0, -2.0,  1.5), (0, 1, .1, .8, .2, -.3)),
    ("review",        (2,  0,  0.0,  0.0, -4),   (0, .35, .75, 1, .8, .2)),
)


def load_character(path):
    with Image.open(path) as source:
        character = ImageOps.exif_transpose(source).convert("RGBA")
    alpha = character.getchannel("A")
    bounds = alpha.getbbox()
    if bounds is None:
        raise ValueError("The input image is completely transparent.")
    if alpha.getextrema()[0] != 0:
        raise ValueError("The input needs a transparent background. Export a cutout PNG.")
    character = character.crop(bounds)
    scale = min(156 / character.width, 164 / character.height)
    size = (max(1, round(character.width * scale)), max(1, round(character.height * scale)))
    return character.resize(size, Image.Resampling.LANCZOS)


def compose_atlas(character):
    atlas = Image.new("RGBA", (COLUMNS * CELL_WIDTH, len(ROWS) * CELL_HEIGHT))
    for row, (_, motion, strengths) in enumerate(ROWS):
        dx, dy, width_percent, height_percent, tilt = motion
        for column, strength in enumerate(strengths):
            size = (
                max(1, round(character.width * (1 + width_percent * strength / 100))),
                max(1, round(character.height * (1 + height_percent * strength / 100))),
            )
            frame = character.resize(size, Image.Resampling.LANCZOS)
            if tilt * strength:
                frame = frame.rotate(tilt * strength, Image.Resampling.BICUBIC, expand=True)
            x = (CELL_WIDTH - frame.width) // 2 + round(dx * strength)
            y = CELL_HEIGHT - 12 - frame.height + round(dy * strength)
            atlas.alpha_composite(frame, (column * CELL_WIDTH + x, row * CELL_HEIGHT + y))
    return atlas


def pack(image, name, output_root):
    name = name.strip()
    if not name:
        raise ValueError("Please provide a nonempty display name.")
    character = load_character(image)
    atlas = compose_atlas(character)
    output_root = output_root.expanduser().resolve()
    output_root.mkdir(parents=True, exist_ok=True)
    slug = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")[:36].rstrip("-") or "pet"
    while True:
        folder = output_root / ("wardrobe-" + slug + "-" + uuid.uuid4().hex[:12])
        try:
            folder.mkdir()
            break
        except FileExistsError:
            continue
    try:
        atlas.save(folder / "spritesheet.png")
        manifest = {
            "id": folder.name,
            "displayName": name,
            "description": "A wardrobe pet with gentle whole-body motions.",
            "spritesheetPath": "spritesheet.png",
        }
        # Publish the manifest last so the desktop app only sees a complete atlas.
        pending = folder / "pet.json.tmp"
        pending.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        pending.replace(folder / "pet.json")
    except BaseException:
        shutil.rmtree(folder)
        raise
    return folder


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", type=Path, required=True, help="Transparent character image")
    parser.add_argument("--name", required=True, help="Display name for this outfit")
    parser.add_argument("--output-root", type=Path, required=True, help="Parent folder for pet packages")
    args = parser.parse_args()
    try:
        folder = pack(args.image, args.name, args.output_root)
    except (OSError, ValueError) as error:
        parser.exit(1, f"Could not pack pet: {error}\n")
    print(folder)


if __name__ == "__main__":
    main()
