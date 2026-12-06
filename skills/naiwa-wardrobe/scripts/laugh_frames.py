#!/usr/bin/env python3
"""Render the fixed Naiwa portrait laughing in the outfit from the supplied PNG."""

import argparse
import io
import json
import os
import struct
import tempfile
import zipfile
from pathlib import Path

from PIL import Image, ImageChops, ImageStat


class UnsupportedPose(ValueError):
    """The supplied image does not match the fixed Naiwa face and canvas."""


def _template_path():
    folder = Path(__file__).resolve().parent
    for path in (folder / "laugh-template.zip", folder.parent / "assets" / "laugh-template.zip"):
        if path.is_file():
            return path
    raise FileNotFoundError("Missing laugh-template.zip beside the script or in the skill assets.")


def _template_image(archive, member):
    with Image.open(io.BytesIO(archive.read(member))) as encoded:
        return encoded.copy()


def _on_gray(image):
    matte = Image.new("RGBA", image.size, (128, 128, 128, 255))
    return Image.alpha_composite(matte, image).convert("RGB")


def _verify_pose(portrait, reference, spec):
    if portrait.size != (spec["width"], spec["height"]) or portrait.getchannel("A").getextrema()[0] != 0:
        raise UnsupportedPose("Laughter requires the original uncropped 518 x 846 transparent Naiwa canvas.")
    full_box = spec["face_box"]
    face = _on_gray(portrait.crop(full_box))
    expected = _on_gray(reference)
    for left, top, right, bottom in spec["probes"]:
        area = (left - full_box[0], top - full_box[1], right - full_box[0], bottom - full_box[1])
        difference = ImageChops.difference(face.crop(area), expected.crop(area))
        if max(ImageStat.Stat(difference).rms) > 9:
            raise UnsupportedPose("This face does not match the original left-facing Naiwa pose. "
                                  "Cropped, mirrored, edited-face and custom-pose images need their own animation.")


def _mesh(archive, frame, spec):
    xs, ys = spec["x"], spec["y"]
    units = spec["fixed_point_units"]
    offsets = struct.iter_unpack("<hh", archive.read(f"{frame:02d}.mesh"))
    source = []
    for y in ys:
        row = []
        for x in xs:
            dx, dy = next(offsets)
            row.append((x + dx / units, y + dy / units))
        source.append(row)
    # PIL expects source corners in top-left, bottom-left, bottom-right, top-right order.
    mesh = []
    for j, (top, bottom) in enumerate(zip(ys, ys[1:])):
        upper, lower = source[j], source[j + 1]
        for i, (left, right) in enumerate(zip(xs, xs[1:])):
            quad = upper[i] + lower[i] + lower[i + 1] + upper[i + 1]
            mesh.append(((left, top, right, bottom), quad))
    return mesh


def _render(portrait, archive, index, spec):
    if not index:
        return portrait
    image = portrait.copy()
    face = _template_image(archive, f"{index:02d}-face.png")
    mask = _template_image(archive, f"{index:02d}-mask.png")
    image.paste(face, tuple(spec["face_box"][:2]), mask)
    transformed = image.transform((image.width, spec["bottom"]), Image.Transform.MESH,
                                  _mesh(archive, index, spec), resample=Image.Resampling.BILINEAR)
    # Every garment and arm pixel comes from this particular portrait. Feet stay planted.
    image.paste(transformed, (0, 0))
    return image


def render_frames(image: Path, destination: Path):
    """Write sixteen 80-ms transparent PNGs and return their ordered paths.

    UnsupportedPose (a ValueError) indicates that the fixed animation cannot be
    applied. A complete render is staged before publishing any output frame.
    """
    image = Path(image).expanduser().resolve()
    destination = Path(destination).expanduser().resolve()
    with Image.open(image) as source:
        portrait = source.convert("RGBA")
    with zipfile.ZipFile(_template_path()) as archive:
        spec = json.loads(archive.read("manifest.json"))
        if spec["version"] != 1:
            raise ValueError("Unsupported Naiwa motion template version.")
        _verify_pose(portrait, _template_image(archive, "neutral.png"), spec)
        outputs = [destination / f"laugh-{index:02d}.png" for index in range(spec["frame_count"])]
        if image in outputs:
            raise ValueError("Keep the outfit portrait separate from its generated frames.")
        destination.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix=".naiwa-render-", dir=destination) as temp:
            for index, output in enumerate(outputs):
                frame = _render(portrait, archive, index, spec)
                frame.save(Path(temp) / output.name, compress_level=4)
            for output in outputs:
                os.replace(Path(temp) / output.name, output)
    return outputs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", type=Path, required=True, help="The dressed, uncropped native portrait")
    parser.add_argument("--output", type=Path, required=True, help="Directory for laugh-00.png to laugh-15.png")
    args = parser.parse_args()
    try:
        paths = render_frames(args.image, args.output)
    except (OSError, ValueError, zipfile.BadZipFile) as error:
        parser.exit(1, f"Could not render laughter: {error}\n")
    print(paths[0].parent)


if __name__ == "__main__":
    main()
