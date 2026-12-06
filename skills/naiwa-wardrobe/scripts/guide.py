"""Make a measured, side-by-side view of the two upright inputs for annotation."""
import argparse
from pathlib import Path

from PIL import Image, ImageDraw, ImageOps


def measured(path, label):
    with Image.open(path) as source:
        photo = ImageOps.exif_transpose(source).convert("RGBA")
    photo.thumbnail((620, 620), Image.Resampling.LANCZOS)
    w, h = photo.size
    left, top = 38, 48
    canvas = Image.new("RGB", (w + left + 30, h + top + 28), "white")
    matte = Image.new("RGBA", photo.size, (224, 226, 226, 255))
    matte.alpha_composite(photo)
    canvas.paste(matte.convert("RGB"), (left, top))
    draw = ImageDraw.Draw(canvas)
    draw.text((left, 3), label, fill="black")
    for i in range(11):
        x = left + round((w - 1) * i / 10)
        y = top + round((h - 1) * i / 10)
        if i % 2 == 0:
            draw.text((x, top - 18), f"{i/10:g}", fill="black", anchor="mt")
            draw.text((left - 8, y), f"{i/10:g}", fill="black", anchor="rm")
        draw.line((x, top - 5, x, top - 1), fill="black")
        draw.line((left - 5, y, left - 1, y), fill="black")
        draw.line((x, top + h, x, top + h + 4), fill="black")
        draw.line((left + w, y, left + w + 4, y), fill="black")
    return canvas


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pet", required=True)
    parser.add_argument("--garment", required=True)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    pet = measured(args.pet, "1. Side-view character")
    garment = measured(args.garment, "2. Front-view top")
    pair = Image.new("RGB", (pet.width + garment.width, max(pet.height, garment.height)), "white")
    pair.paste(pet)
    pair.paste(garment, (pet.width, 0))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    pair.save(args.output, format="PNG")


if __name__ == "__main__":
    main()
