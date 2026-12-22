#!/usr/bin/env python3
"""Draw the turn arrows for the Band: scripts/make_band_icons.py. Needs Pillow."""
import math
import os
import shutil
import subprocess
import sys

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "watch", "src", "common")
SIZE, FINE = 108, 6
WHITE, FAINT = (255, 255, 255, 255), (255, 255, 255, 90)
WIDTH = 13


def rounded(points, radius=16):
    """The same path with its corners replaced by curves."""
    path = [points[0]]
    for a, b, c in zip(points, points[1:], points[2:]):
        def towards(p, q, r):
            d = math.dist(p, q)
            t = min(r, d / 2) / d
            return p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t
        s, e = towards(b, a, radius), towards(b, c, radius)
        for i in range(13):
            t = i / 12
            path.append(tuple((1 - t) ** 2 * s[k] + 2 * t * (1 - t) * b[k] + t * t * e[k] for k in (0, 1)))
    return path + [points[-1]]


class Icon:
    def __init__(self):
        self.image = Image.new("RGBA", (SIZE * FINE, SIZE * FINE), (0, 0, 0, 0))
        self.draw = ImageDraw.Draw(self.image)

    def at(self, p):
        return p[0] * SIZE * FINE / 100, p[1] * SIZE * FINE / 100

    def dot(self, p, r, fill=WHITE):
        x, y = self.at(p)
        r *= SIZE * FINE / 100
        self.draw.ellipse((x - r, y - r, x + r, y + r), fill=fill)

    def line(self, points, fill=WHITE, width=WIDTH, radius=16):
        path = rounded(points, radius) if len(points) > 2 else points
        for a, b in zip(path, path[1:]):
            self.draw.line([self.at(a), self.at(b)], fill=fill, width=int(width * SIZE * FINE / 100))
        for p in path:
            self.dot(p, width / 2, fill)

    def arrow(self, points, radius=16, fill=WHITE):
        """A line that ends in a head at its last point."""
        (ax, ay), (bx, by) = points[-2], points[-1]
        d = math.dist((ax, ay), (bx, by))
        ux, uy = (bx - ax) / d, (by - ay) / d
        base = (bx - ux * 24, by - uy * 24)
        self.line(points[:-1] + [(bx - ux * 16, by - uy * 16)], fill, radius=radius)
        head = [(bx, by), (base[0] - uy * 21, base[1] + ux * 21), (base[0] + uy * 21, base[1] - ux * 21)]
        self.draw.polygon([self.at(p) for p in head], fill=fill)

    def save(self, name, mirror=False):
        small = self.image.resize((SIZE, SIZE), Image.LANCZOS)
        if mirror:
            small = small.transpose(Image.FLIP_LEFT_RIGHT)
        # A few greys of white are enough; the files stay around 1 KB.
        small.save(os.path.join(OUT, "turn", name + ".png"), optimize=True)


def left_and_right(kind, draw):
    icon = Icon()
    draw(icon)
    icon.save(kind + "Left" if kind != "" else "left")
    icon.save(kind + "Right" if kind != "" else "right", mirror=True)


def straight(name):
    icon = Icon()
    icon.arrow([(50, 94), (50, 8)])
    icon.save(name)


class Pen:
    """Draws on a mark in units of the finished 48 x 48 picture, heading up."""
    def __init__(self, image):
        self.image = image

    def shape(self, points, fill):
        layer = Image.new("RGBA", self.image.size, (0, 0, 0, 0))
        ImageDraw.Draw(layer).polygon([(x * FINE, y * FINE) for x, y in points], fill=fill)
        self.image.alpha_composite(layer)

    def box(self, x, y, w, h, r, fill):
        layer = Image.new("RGBA", self.image.size, (0, 0, 0, 0))
        ImageDraw.Draw(layer).rounded_rectangle((x * FINE, y * FINE, (x + w) * FINE, (y + h) * FINE), r * FINE, fill=fill)
        self.image.alpha_composite(layer)

    def round(self, x, y, r, fill):
        self.box(x - r, y - r, 2 * r, 2 * r, r, fill)


DEEP = (6, 38, 77, 255)


def arrow_mark(pen):
    for grow, colour in ((4.5, DEEP), (0, WHITE)):
        tip, wing, notch = 6 - grow * 1.1, 14.5 + grow, 33 + grow
        pen.shape([(24, tip), (24 + wing, 41 + grow * 0.7), (24, notch), (24 - wing, 41 + grow * 0.7)], colour)


def bike_mark(pen):
    """A rider on a motorbike, seen from above."""
    for g, body, person in ((2.6, DEEP, DEEP), (0, WHITE, (255, 138, 31, 255))):
        pen.box(21.4 - g, 3 - g, 5.2 + 2 * g, 42 + 2 * g, 2.6 + g, body)
        pen.box(12 - g, 12 - g, 24 + 2 * g, 3.6 + 2 * g, 1.8 + g, body)
        pen.box(19 - g, 30 - g, 10 + 2 * g, 12 + 2 * g, 4 + g, body)
        pen.box(13.5 - g, 19.5 - g, 21 + 2 * g, 9 + 2 * g, 4.5 + g, person)
    pen.round(24, 23, 5.4, DEEP)
    pen.round(24, 23, 4, (255, 212, 170, 255))


def car_mark(pen):
    for g, body in ((2.6, DEEP), (0, WHITE)):
        pen.box(13 - g, 3 - g, 22 + 2 * g, 42 + 2 * g, 7 + g, body)
        pen.box(10.5 - g, 14 - g, 27 + 2 * g, 3 + 2 * g, 1.5 + g, body)
    glass = (30, 70, 120, 255)
    pen.shape([(16, 18), (32, 18), (30, 24), (18, 24)], glass)
    pen.shape([(18, 35), (30, 35), (32, 40), (16, 40)], glass)
    pen.box(14.5, 4.5, 5, 3, 1.4, (255, 213, 46, 255))
    pen.box(28.5, 4.5, 5, 3, 1.4, (255, 213, 46, 255))


def dot_mark(pen):
    pen.shape([(24, 0.5), (35, 17), (13, 17)], DEEP)
    pen.shape([(24, 4.5), (31.5, 16), (16.5, 16)], WHITE)
    pen.round(24, 26, 14.5, DEEP)
    pen.round(24, 26, 12.5, WHITE)
    pen.round(24, 26, 8.5, (47, 139, 255, 255))


def main():
    os.makedirs(os.path.join(OUT, "turn"), exist_ok=True)
    straight("straight")
    straight("depart")
    left_and_right("", lambda i: i.arrow([(68, 94), (68, 42), (8, 42)]))
    left_and_right("slight", lambda i: i.arrow([(62, 94), (62, 58), (24, 12)]))
    left_and_right("sharp", lambda i: i.arrow([(72, 94), (72, 20), (18, 72)], radius=14))
    left_and_right("uTurn", lambda i: i.arrow([(76, 94), (76, 16), (30, 16), (30, 80)], radius=23))

    def keep(i):
        i.line([(58, 94), (58, 60), (80, 26), (80, 12)], FAINT)
        i.arrow([(50, 94), (50, 60), (26, 34), (26, 6)])
    left_and_right("keep", keep)

    icon = Icon()
    icon.line([(80, 94), (80, 72), (50, 46), (50, 36)], FAINT)
    icon.arrow([(50, 94), (50, 8)])
    icon.save("merge")

    # Traffic goes round anticlockwise in Vietnam: in from below, out to the right.
    icon = Icon()
    centre, r = (46, 46), 24
    ring = [(centre[0] + r * math.cos(math.radians(a)), centre[1] + r * math.sin(math.radians(a))) for a in range(0, 361, 6)]
    icon.line(ring, FAINT, radius=0.01)
    icon.line([(46, 95), (46, 70)])
    icon.line([p for a, p in zip(range(0, 361, 6), ring) if a <= 90], radius=0.01)
    icon.arrow([(68, 46), (98, 46)])
    icon.save("roundabout")

    icon = Icon()
    icon.draw.polygon([icon.at(p) for p in [(12, 54), (88, 54), (76, 76), (24, 76)]], fill=WHITE)
    icon.draw.rectangle([icon.at((30, 30)), icon.at((70, 48))], fill=WHITE)
    icon.draw.rectangle([icon.at((56, 14)), icon.at((64, 30))], fill=WHITE)
    icon.line([(12, 90), (30, 85), (50, 90), (70, 85), (88, 90)], FAINT, width=6)
    icon.save("ferry")

    for name, colour in (("stop", (255, 200, 61, 255)), ("arrive", (94, 224, 138, 255))):
        icon = Icon()
        icon.draw.polygon([icon.at(p) for p in [(24, 48), (76, 48), (50, 95)]], fill=colour)
        icon.dot((50, 36), 29.5, colour)
        icon.dot((50, 36), 11, (0, 0, 0, 255))
        icon.save(name)

    # The rider on the map. One picture for every 15 degrees: rotating on the Band turns around a corner
    # and depends on the firmware.
    shutil.rmtree(os.path.join(OUT, "mark"), ignore_errors=True)
    os.makedirs(os.path.join(OUT, "mark"))
    for name, draw in (("arrow", arrow_mark), ("bike", bike_mark), ("car", car_mark), ("dot", dot_mark)):
        mark = Image.new("RGBA", (48 * FINE, 48 * FINE), (0, 0, 0, 0))
        draw(Pen(mark))
        for angle in range(0, 360, 15):
            turned = mark.rotate(-angle, resample=Image.BICUBIC).resize((48, 48), Image.LANCZOS)
            turned.quantize(24, method=Image.Quantize.FASTOCTREE).save(os.path.join(OUT, "mark", f"{name}-{angle}.png"), optimize=True)

    subprocess.run([sys.executable, os.path.join(HERE, "make_icon.py"), "192", os.path.join(OUT, "logo.png"), "round"], check=True)


main()
