#!/usr/bin/env python3
"""Fit one photographed T-shirt to the visible torso and near sleeve of a side-facing pet."""

import argparse
import json
import math
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageEnhance, ImageFilter, ImageOps

ASSETS = Path(__file__).resolve().parents[1] / "assets"
# WorkBuddy packages store reusable art under templates/.
if not ASSETS.is_dir():
    ASSETS = ASSETS.parent / "templates"
BUNDLED_PET = ASSETS / "naiwa-side.png"
BUNDLED_LAYOUT = ASSETS / "naiwa-side.json"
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


def curved_edge(first, middle, last, second_half, bend):
    # Use arc lengths to parameterize the tangents even for an oblique neckline.
    # At a change of slope the middle tangent is flat, keeping the curve inside
    # the vertical range of its neighbors. The original shirt is sampled linearly.
    left_span, right_span = math.dist(first, middle), math.dist(middle, last)
    if min(left_span, right_span) <= 0:
        raise ValueError("The neckline and hem require distinct landmarks")
    left_slope = (middle[1] - first[1]) / left_span
    right_slope = (last[1] - middle[1]) / right_span
    center_slope = 0
    if left_slope * right_slope > 0:
        center_slope = 2 / (1 / left_slope + 1 / right_slope)
    if second_half:
        a, b = middle, last
        tangent_a, tangent_b = center_slope * right_span, right_slope * right_span
    else:
        a, b = first, middle
        tangent_a, tangent_b = left_slope * left_span, center_slope * left_span
    values = []
    for step in range(13):
        t = step / 12
        x = a[0] + (b[0] - a[0]) * t
        y = a[1] + (b[1] - a[1]) * t
        if bend:
            even = t * t * (3 - 2 * t)
            y = (1 - even) * a[1] + even * b[1] + t * (1 - t) * ((1 - t) * tangent_a - t * tangent_b)
        values.append((x, y))
    return values


def panel_mesh(points, refine=False, bend=False):
    # A center below the sleeve junctions keeps the original neckline indentation.
    left, right, hem = points[9], points[5], points[7]
    center = tuple((left[i] + right[i]) * 0.34 + hem[i] * 0.32 for i in (0, 1))
    triangles = []
    for i, point in enumerate(points):
        edge = [point, points[(i + 1) % len(points)]]
        if refine and i in (1, 2, 6, 7):
            start = 1 if i < 6 else 6
            edge = curved_edge(*points[start:start + 3], i != start, bend)
        triangles.extend((center, a, b) for a, b in zip(edge, edge[1:]))
    return triangles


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


def warp_piece(garment, source, source_mesh, target_mesh, size, label):
    image = clip_rgba(garment, mask_polygon(garment.size, source))
    layer = Image.new("RGBA", size)
    for tri_s, tri_t in zip(source_mesh, target_mesh):
        warp_triangle(image, layer, tri_s, tri_t, label)
    return layer


def shade_fabric(shirt, pet, protection):
    # Extract broad variations in lighting without imprinting the character's
    # small details. Excluded areas contribute neutral illumination to the blur.
    illumination = ImageOps.grayscale(pet).point(lambda v: min(235, max(105, v)))
    valid = ImageChops.multiply(pet.getchannel("A"), ImageOps.invert(protection))
    illumination = Image.composite(illumination, Image.new("L", pet.size, 180), valid)
    illumination = illumination.filter(ImageFilter.GaussianBlur(max(2, min(pet.size) / 34)))
    mix = illumination.point(lambda v: round(255 * (min(222, max(123, v)) - 123) / 99))
    rgb = shirt.convert("RGB")
    brightness = ImageEnhance.Brightness(rgb)
    shaded = Image.composite(brightness.enhance(1.055), brightness.enhance(0.925), mix)
    shaded.putalpha(shirt.getchannel("A"))
    return shaded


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
    smooth = layout.get("smooth_garment_curves", False)
    shade = layout.get("shade_garment", False)
    if type(smooth) is not bool or type(shade) is not bool:
        raise ValueError("smooth_garment_curves and shade_garment must be true or false")
    shirt = warp_piece(garment, source_panel, panel_mesh(source_panel, smooth),
                       panel_mesh(target_panel, smooth, bend=True), canvas, "torso panel")
    sleeve = warp_piece(garment, source_sleeve, sleeve_mesh(source_sleeve),
                        sleeve_mesh(target_sleeve), canvas, "near sleeve")
    shirt.alpha_composite(sleeve)
    shirt = shirt.resize(pet.size, LANCZOS)
    if shirt.getchannel("A").getbbox() is None:
        raise ValueError("The source garment pieces are empty; check garment alpha and landmarks")
    clip_to_pet = layout.get("clip_garment_to_pet", False)
    if type(clip_to_pet) is not bool:
        raise ValueError("clip_garment_to_pet must be true or false")
    polygons = layout.get("foreground", [])
    if not isinstance(polygons, list):
        raise ValueError("foreground must be a list of polygons")
    protection = Image.new("L", pet.size)
    if polygons:
        # Cut a hole in the garment before compositing. Repainting the pet here
        # would double the alpha of soft fur and antialiased character outlines.
        protection = Image.new("L", canvas)
        draw = ImageDraw.Draw(protection)
        for points in polygons:
            draw.polygon(polygon(points, canvas, "foreground"), fill=255)
        protection = protection.resize(pet.size, LANCZOS)
    if shade:
        shirt = shade_fabric(shirt, pet, protection)
    if polygons:
        if not clip_to_pet:
            protection = ImageChops.multiply(protection, pet.getchannel("A"))
        shirt.putalpha(ImageChops.multiply(shirt.getchannel("A"), ImageOps.invert(protection)))
    if clip_to_pet:
        # Blend garment color inside the existing figure, using the original
        # silhouette as the final alpha, including its partially covered edge pixels.
        silhouette = pet.getchannel("A")
        coverage = ImageChops.multiply(shirt.getchannel("A"), silhouette.point(lambda alpha: 255 if alpha else 0))
        result = Image.composite(shirt.convert("RGB"), pet.convert("RGB"), coverage)
        result.putalpha(silhouette)
        return result
    return Image.alpha_composite(pet, shirt)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--garment", required=True, type=Path, help="Front-view T-shirt photo")
    parser.add_argument("--layout", required=True, type=Path,
                        help="Garment landmarks JSON with a source field; use a full layout with --pet")
    parser.add_argument("--output", type=Path, help="Export only the dressed PNG at this path")
    parser.add_argument("--name", default="奶蛙·新衣", help="Name shown in the user's wardrobe")
    parser.add_argument("--pet", type=Path, help="Optional custom side-profile pet; defaults to the bundled character")
    parser.add_argument("--max-side", type=int, default=1024, help="Longest output edge in pixels (default 1024)")
    args = parser.parse_args()
    try:
        if not 64 <= args.max_side <= 2048:
            raise ValueError("--max-side must be between 64 and 2048")
        if not args.output and sys.platform not in ("darwin", "win32"):
            raise ValueError("Local try-on supports macOS or Windows. Use --output for an image-only export.")
        if args.output and args.output.suffix.lower() != ".png":
            raise ValueError("--output must be a PNG path")
        pet_path = args.pet if args.pet is not None else BUNDLED_PET
        sources = (pet_path, args.garment, args.layout, BUNDLED_PET, BUNDLED_LAYOUT)
        if args.output and args.output.resolve() in {path.resolve() for path in sources}:
            raise ValueError("Choose an output path distinct from the source files")
        layout = json.loads(args.layout.read_text(encoding="utf-8"))
        if args.pet is None:
            if not isinstance(layout, dict) or set(layout) != {"source"}:
                raise ValueError("With the bundled pet, the garment layout must contain only 'source'")
            preset = json.loads(BUNDLED_LAYOUT.read_text(encoding="utf-8"))
            if not isinstance(preset, dict):
                raise ValueError("Bundled character layout must be a JSON object")
            layout = {**preset, "source": layout["source"]}
        result = dress(pet_path, args.garment, layout, args.max_side)
        if args.output:
            args.output.parent.mkdir(parents=True, exist_ok=True)
            result.save(args.output, format="PNG")
            print(args.output)
            return

        # The two platform publishers store full outfits in the current user's
        # wardrobe before starting or refreshing the desktop viewer.
        with tempfile.TemporaryDirectory(prefix="naiwa-fitting-") as work:
            fitted = Path(work) / "fitted.png"
            result.save(fitted, format="PNG")
            publisher = "wardrobe.py" if sys.platform == "darwin" else "desktop_pet.py"
            cmd = [sys.executable, str(Path(__file__).with_name(publisher)), "--image", str(fitted), "--name", args.name]
            if sys.platform == "darwin" and (args.pet or result.size != (518, 846)):
                cmd.append("--static")
            raise SystemExit(subprocess.run(cmd).returncode)
    except (ValueError, OSError, KeyError, TypeError, Image.DecompressionBombError) as exc:
        parser.exit(2, f"Could not dress pet: {exc}\n")


if __name__ == "__main__":
    main()
