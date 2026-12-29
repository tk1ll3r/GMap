#!/usr/bin/env python3
"""Draw the app icons: scripts/art/make_icon.py <size> <out.png> [round]. No packages needed."""
import math
import struct
import sys
import zlib

# Everything below is in a 0..1 square, y down.
ARROW = [(0.500, 0.175), (0.735, 0.765), (0.500, 0.640), (0.265, 0.765)]
TOP, BOTTOM = (24, 146, 200), (5, 56, 104)
ROAD = (14, 106, 158)


def segment(px, py, a, b):
    dx, dy = b[0] - a[0], b[1] - a[1]
    t = max(0.0, min(1.0, ((px - a[0]) * dx + (py - a[1]) * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - a[0] - t * dx, py - a[1] - t * dy)


def arrow(px, py):
    """Signed distance to the arrow, negative inside."""
    inside, near = False, 9.0
    for i, a in enumerate(ARROW):
        b = ARROW[(i + 1) % len(ARROW)]
        near = min(near, segment(px, py, a, b))
        if (a[1] > py) != (b[1] > py) and px < (b[0] - a[0]) * (py - a[1]) / (b[1] - a[1]) + a[0]:
            inside = not inside
    return -near if inside else near


def road_centre(y):
    """The road runs up behind the arrow in a gentle S."""
    return 0.5 + 0.20 * math.sin((y - 0.42) * math.pi * 1.15)


def mix(a, b, t):
    t = max(0.0, min(1.0, t))
    return tuple(x + (y - x) * t for x, y in zip(a, b))


def main():
    size, out = int(sys.argv[1]), sys.argv[2]
    rounded = len(sys.argv) > 3
    soft = 1.2 / size
    rows = bytearray()
    for j in range(size):
        y = (j + 0.5) / size
        rows.append(0)
        ground = mix(TOP, BOTTOM, y)
        centre, slope = road_centre(y), (road_centre(y + 0.001) - road_centre(y - 0.001)) / 0.002
        lean = math.sqrt(1 + slope * slope)
        for i in range(size):
            x = (i + 0.5) / size
            colour = ground
            off = abs(x - centre) / lean
            colour = mix(ROAD, colour, (off - 0.150) / soft + 0.5)
            if (y * 7.0) % 1.0 < 0.55:
                colour = mix((160, 214, 238), colour, (off - 0.011) / soft + 0.5)
            d = arrow(x, y) - 0.022
            colour = mix((2, 34, 66), colour, 0.72 + d / 0.10)
            colour = mix((255, 255, 255), colour, d / soft + 0.5)
            pixel = [int(v + 0.5) for v in colour]
            if rounded:
                pixel.append(int(255 * max(0.0, min(1.0, (0.5 - math.hypot(x - 0.5, y - 0.5)) / soft + 0.5))))
            rows += bytes(pixel)

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    head = struct.pack(">IIBBBBB", size, size, 8, 6 if rounded else 2, 0, 0, 0)
    with open(out, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head) + chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b""))


main()
