"""Generate synthetic RGBA art for the Mac hover smoke test using the standard library."""
import math
from pathlib import Path
import struct
import sys
import zlib

WIDTH, HEIGHT = 518, 846


def ellipse(row, y, cx, cy, rx, ry, rgba):
    t = 1 - ((y - cy) / ry) ** 2
    if t <= 0:
        return
    extent = rx * math.sqrt(t)
    left, right = math.ceil(cx - extent), math.floor(cx + extent)
    row[left * 4:(right + 1) * 4] = bytes(rgba) * (right - left + 1)


def chunk(label, data):
    return struct.pack(">I", len(data)) + label + data + struct.pack(">I", zlib.crc32(label + data))


def write_sprite(path, frame=None):
    body = (24, 138, 120, 255)
    face = (25, 28, 38, 255)
    pixels = bytearray()
    for y in range(HEIGHT):
        row = bytearray(WIDTH * 4)
        ellipse(row, y, 259, 423, 177, 311, body)
        for x in (200, 318):
            ellipse(row, y, x, 305, 14, 20, face)
        gape = 7 if frame is None else 19 + frame * 4
        ellipse(row, y, 259, 399, 49, gape, face)
        pixels.append(0)  # PNG scanline filter None
        pixels.extend(row)
    header = struct.pack(">IIBBBBB", WIDTH, HEIGHT, 8, 6, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
                     + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))


def main():
    target = Path(sys.argv[1])
    target.mkdir(parents=True, exist_ok=True)
    frames = target / "Naiwa-Laugh"
    frames.mkdir(exist_ok=True)
    write_sprite(target / "Naiwa-Outfit.png")
    for index in range(12):
        write_sprite(frames / f"laugh-{index:02d}.png", index)


if __name__ == "__main__":
    main()
