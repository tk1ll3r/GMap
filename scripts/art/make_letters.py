#!/usr/bin/env python3
"""Turn the Band's bold font into outlines for the street names on its map: scripts/art/make_letters.py. Needs fontTools.

Core/Sources/BandMap/Resources/letters.bin, all numbers little endian:
  u16 number of letters, then for each: u16 code point, u16 advance, u8 number of rings,
  for each ring: u8 number of points, then i16 x, i16 y (y down, baseline at 0). Unit: a thousandth of the letter size.
"""
import os
import struct
import unicodedata

from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.ttLib import TTFont

HERE = os.path.dirname(os.path.abspath(__file__))
FONT = os.path.join(HERE, "..", "..", "watch", "src", "common", "bold.ttf")
OUT = os.path.join(HERE, "..", "..", "Core", "Sources", "BandMap", "Resources", "letters.bin")
STEPS = 4


def rings(pen):
    out, ring = [], []
    for kind, points in pen.value:
        if kind == "moveTo":
            ring = [points[0]]
        elif kind == "lineTo":
            ring.append(points[0])
        elif kind == "qCurveTo":
            # Between two control points lies an implied point on the curve.
            if points[-1] is None:
                start = tuple((points[0][k] + points[-2][k]) / 2 for k in (0, 1))
                ring, points = [start], points[:-1] + (start,)
            a = ring[-1]
            for i, c in enumerate(points[:-1]):
                last = i == len(points) - 2
                b = points[-1] if last else tuple((c[k] + points[i + 1][k]) / 2 for k in (0, 1))
                for s in range(1, STEPS + 1):
                    t = s / STEPS
                    ring.append(tuple((1 - t) ** 2 * a[k] + 2 * t * (1 - t) * c[k] + t * t * b[k] for k in (0, 1)))
                a = b
        elif kind in ("closePath", "endPath"):
            if len(ring) > 1 and ring[0] == ring[-1]:
                ring.pop()
            if len(ring) >= 3:
                out.append(ring)
            ring = []
    return out


def main():
    font = TTFont(FONT)
    glyphs, unit = font.getGlyphSet(), font["head"].unitsPerEm
    data, count = b"", 0
    for code, name in sorted(font.getBestCmap().items()):
        if code > 0xFFFF or unicodedata.category(chr(code)).startswith("C"):
            continue
        pen = DecomposingRecordingPen(glyphs)
        glyphs[name].draw(pen)
        shape = rings(pen)
        assert len(shape) < 256 and all(len(r) < 256 for r in shape), name
        data += struct.pack("<HHB", code, round(glyphs[name].width * 1000 / unit), len(shape))
        for ring in shape:
            data += struct.pack("<B", len(ring))
            for x, y in ring:
                data += struct.pack("<hh", round(x * 1000 / unit), round(-y * 1000 / unit))
        count += 1
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "wb") as out:
        out.write(struct.pack("<H", count) + data)
    print(count, "letters,", len(data) + 2, "bytes")


main()
