#!/usr/bin/env python3
"""Fit one photographed T-shirt to the visible torso and near sleeve of a side-facing pet."""

import argparse
import json
import math
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageOps

PANEL = (
    "top_left", "neck_left", "neck_dip", "neck_right", "top_right",
    "side_right", "hem_right", "hem_center", "hem_left", "side_left",
)
SCALE = 2
LANCZOS = Image.Resampling.LANCZOS


def coord(value, size, label):
    if not isinstance(value, list) or len(value) != 2 or not all(
        type(v) in (float, int) and math.isfinite(v) and 0 <= v <= 1 for v in value
    ):
        raise ValueError(f"{label} must be [x, y] in normalized coordinates from 0 to 1")
    return value[0] * size[0], value[1] * size[1]


def polygon(value, size, label, count=None):
    if not isinstance(value, list) or (count is not None and len(value) != count) or len(value) < 3:
        raise ValueError(f"{label} needs {count or 'at least three'} points")
    points = [coord(p, size, label) for p in value]
    if len(set(points)) != len(points):
        raise ValueError(f"{label} contains duplicate points; omit the closing point")
    return points


def read_pieces(data, size, label):
    if not isinstance(data, dict) or not isinstance(data.get("panel"), dict):
        raise ValueError(f"{label}.panel must contain the ten named landmarks")
    if set(data["panel"]) != set(PANEL):
        raise ValueError(f"{label}.panel requires precisely: {', '.join(PANEL)}")
    panel = [coord(data["panel"][name], size, f"{label}.panel.{name}") for name in PANEL]
    sleeve = polygon(data.get("sleeve"), size, f"{label}.sleeve", 4)
    return panel, sleeve


def mask_polygon(size, points):
    mask = Image.new("L", size)
    ImageDraw.Draw(mask).polygon(points, fill=255)
    return mask


def clip_rgba(image, mask):
    clipped = image.copy()
    clipped.putalpha(ImageChops.multiply(image.getchannel("A"), mask))
    return clipped


def area(a, b, c):
    return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])


def panel_mesh(points):
    # A center below the sleeve junctions keeps the original neckline indentation.
    left, right, hem = points[9], points[5], points[7]
    center = tuple((left[i] + right[i]) * 0.34 + hem[i] * 0.32 for i in (0, 1))
    return [(center, p, points[(i + 1) % len(points)]) for i, p in enumerate(points)]


def sleeve_mesh(points):
    return [(points[0], points[1], points[2]), (points[0], points[2], points[3])]


def warp_triangle(image, layer, source, target, label):
    # Pillow's affine transform maps local output pixel coordinates to source pixels.
    if area(*source) < 0.01 or area(*target) < 0.01:
        raise ValueError(f"{label} folds or collapses; use clockwise screen-relative landmarks "
                         "and keep the collar above the torso center")
    x0 = max(0, math.floor(min(p[0] for p in target)))
    y0 = max(0, math.floor(min(p[1] for p in target)))
    x1 = min(layer.width, math.ceil(max(p[0] for p in target)) + 1)
    y1 = min(layer.height, math.ceil(max(p[1] for p in target)) + 1)
    if x1 <= x0 or y1 <= y0:
        raise ValueError(f"{label} has no visible area")
    t0, t1, t2 = target
    dx1, dy1 = t1[0] - t0[0], t1[1] - t0[1]
    dx2, dy2 = t2[0] - t0[0], t2[1] - t0[1]
    determinant = area(*target)
    coefficients = []
    for axis in (0, 1):
        u, v = source[1][axis] - source[0][axis], source[2][axis] - source[0][axis]
        a = (u * dy2 - v * dy1) / determinant
        b = (v * dx1 - u * dx2) / determinant
        coefficients.extend((a, b, source[0][axis] + a * (x0 - t0[0]) + b * (y0 - t0[1])))
    tile_size = x1 - x0, y1 - y0
    tile = image.transform(tile_size, Image.Transform.AFFINE, coefficients, Image.Resampling.BICUBIC)
    tile_mask = mask_polygon(tile_size, [(x - x0, y - y0) for x, y in target])
    layer.paste(tile, (x0, y0), tile_mask)


def warp_piece(garment, source, target, size, mesh, label):
    image = clip_rgba(garment, mask_polygon(garment.size, source))
    layer = Image.new("RGBA", size)
    for tri_s, tri_t in zip(mesh(source), mesh(target)):
        warp_triangle(image, layer, tri_s, tri_t, label)
    return layer


def read_image(path, max_side):
    with Image.open(path) as original:
        upright = ImageOps.exif_transpose(original)
        image = upright.convert("RGBA")
    image.thumbnail((max_side, max_side), LANCZOS)
    return image


def dress(pet_path, garment_path, layout, max_side):
    if not isinstance(layout, dict) or layout.get("facing") not in ("left", "right"):
        raise ValueError("Set facing to left or right, matching the original side-profile pet")
    pet = read_image(pet_path, max_side)
    garment = read_image(garment_path, max_side * SCALE)
    canvas = (pet.width * SCALE, pet.height * SCALE)
    outline = layout.get("pet_outline")
    if outline is not None:
        points = polygon(outline, canvas, "pet_outline")
        mask = mask_polygon(canvas, points).resize(pet.size, LANCZOS)
        pet = clip_rgba(pet, mask)
    elif pet.getchannel("A").getextrema()[0] == 255:
        raise ValueError("This pet image has an opaque background; provide pet_outline")
    if pet.getchannel("A").getbbox() is None:
        raise ValueError("The pet cutout is empty")
    source_panel, source_sleeve = read_pieces(layout.get("source"), garment.size, "source")
    target_panel, target_sleeve = read_pieces(layout.get("target"), canvas, "target")
    shirt = warp_piece(garment, source_panel, target_panel, canvas, panel_mesh, "torso panel")
    sleeve = warp_piece(garment, source_sleeve, target_sleeve, canvas, sleeve_mesh, "near sleeve")
    shirt.alpha_composite(sleeve)
    shirt = shirt.resize(pet.size, LANCZOS)
    if shirt.getchannel("A").getbbox() is None:
        raise ValueError("The source garment pieces are empty; check garment alpha and landmarks")
    polygons = layout.get("foreground", [])
    if not isinstance(polygons, list):
        raise ValueError("foreground must be a list of polygons")
    if polygons:
        # Cut a hole in the garment before compositing. Repainting the pet here
        # would double the alpha of soft fur and antialiased character outlines.
        protection = Image.new("L", canvas)
        draw = ImageDraw.Draw(protection)
        for points in polygons:
            draw.polygon(polygon(points, canvas, "foreground"), fill=255)
        protected_pet = ImageChops.multiply(protection.resize(pet.size, LANCZOS), pet.getchannel("A"))
        shirt.putalpha(ImageChops.multiply(shirt.getchannel("A"), ImageOps.invert(protected_pet)))
    return Image.alpha_composite(pet, shirt)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("pet", "garment", "layout", "output"):
        parser.add_argument(f"--{name}", required=True, type=Path)
    parser.add_argument("--max-side", type=int, default=1024, help="Longest output edge in pixels (default 1024)")
    args = parser.parse_args()
    try:
        if not 64 <= args.max_side <= 2048:
            raise ValueError("--max-side must be between 64 and 2048")
        if args.output.suffix.lower() != ".png":
            raise ValueError("--output must be a PNG path")
        if args.output.resolve() in {path.resolve() for path in (args.pet, args.garment, args.layout)}:
            raise ValueError("Choose an output path distinct from the source files")
        layout = json.loads(args.layout.read_text(encoding="utf-8"))
        result = dress(args.pet, args.garment, layout, args.max_side)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        result.save(args.output, format="PNG")
    except (ValueError, OSError, KeyError, TypeError, Image.DecompressionBombError) as exc:
        parser.exit(2, f"Could not dress pet: {exc}\n")
    print(args.output)


if __name__ == "__main__":
    main()
