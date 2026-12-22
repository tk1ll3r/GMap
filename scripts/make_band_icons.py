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
FINE = 6
# Drawn in both sizes that the Band shows: next to the distance on the map, and large on the face without one.
SIZES = {"turn": 50, "large": 112}
SIZE = max(SIZES.values())
WHITE, FAINT = (255, 255, 255, 255), (255, 255, 255, 90)
WIDTH = 18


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

    def line(self, points, fill=WHITE, width=WIDTH, radius=14):
        path = rounded(points, radius) if len(points) > 2 else points
        for a, b in zip(path, path[1:]):
            self.draw.line([self.at(a), self.at(b)], fill=fill, width=int(width * SIZE * FINE / 100))
        for p in path:
            self.dot(p, width / 2, fill)

    def arrow(self, points, radius=14, barb=33):
        """A line that ends in an open head at its last point."""
        (ax, ay), (bx, by) = points[-2], points[-1]
        self.line(points, radius=radius)
        back = math.atan2(ay - by, ax - bx)
        for side in (-1, 1):
            a = back + side * math.radians(43)
            self.line([(bx, by), (bx + barb * math.cos(a), by + barb * math.sin(a))])

    def save(self, name, mirror=False):
        for folder, size in SIZES.items():
            small = self.image.resize((size, size), Image.LANCZOS)
            if mirror:
                small = small.transpose(Image.FLIP_LEFT_RIGHT)
            # A few greys of white are enough; the files stay around 1 KB.
            small.save(os.path.join(OUT, folder, name + ".png"), optimize=True)


def left_and_right(kind, draw):
    icon = Icon()
    draw(icon)
    icon.save(kind + "Left" if kind != "" else "left")
    icon.save(kind + "Right" if kind != "" else "right", mirror=True)


def straight(name):
    icon = Icon()
    icon.arrow([(50, 91), (50, 12)])
    icon.save(name)


class Pen:
    """Draws on a mark in units of the finished 52 x 52 picture, heading up."""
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


LIGHT, BLUE, DEEP = (89, 159, 240, 255), (30, 115, 232, 255), (24, 78, 150, 255)
ORANGE, SKIN = (255, 138, 31, 255), (255, 212, 170, 255)


def disc(pen):
    pen.round(26, 26, 25.8, (0, 0, 0, 60))
    pen.round(26, 26, 25, WHITE)


def arrow_mark(pen):
    disc(pen)
    pen.shape([(26, 11), (13.5, 40), (26, 34.5)], LIGHT)
    pen.shape([(26, 11), (38.5, 40), (26, 34.5)], BLUE)


def bike_mark(pen):
    """A rider on a motorbike, seen from above."""
    disc(pen)
    pen.box(23.4, 7, 5.2, 38, 2.6, DEEP)
    pen.box(15, 14.5, 22, 3.2, 1.6, DEEP)
    pen.box(21, 32, 10, 11, 4, BLUE)
    pen.box(16, 21.5, 20, 9, 4.5, ORANGE)
    pen.round(26, 25, 5.2, DEEP)
    pen.round(26, 25, 3.6, SKIN)


def car_mark(pen):
    disc(pen)
    pen.box(16.5, 8, 19, 36, 6, BLUE)
    pen.box(14.5, 17, 23, 2.8, 1.4, BLUE)
    pen.shape([(19, 20), (33, 20), (31, 25), (21, 25)], WHITE)
    pen.shape([(21, 35), (31, 35), (33, 39), (19, 39)], WHITE)


def dot_mark(pen):
    pen.shape([(26, 1), (38, 17), (14, 17)], WHITE)
    pen.shape([(26, 5.5), (33.5, 16), (18.5, 16)], BLUE)
    pen.round(26, 28, 16, WHITE)
    pen.round(26, 28, 11.5, BLUE)


def main():
    for folder in SIZES:
        shutil.rmtree(os.path.join(OUT, folder), ignore_errors=True)
        os.makedirs(os.path.join(OUT, folder))
    straight("straight")
    straight("depart")
    left_and_right("", lambda i: i.arrow([(89, 90), (89, 39), (13, 39)]))
    left_and_right("slight", lambda i: i.arrow([(68, 90), (68, 62), (24, 18)]))
    left_and_right("sharp", lambda i: i.arrow([(86, 90), (86, 13), (19, 72)], radius=12, barb=31))
    left_and_right("uTurn", lambda i: i.arrow([(87, 90), (87, 11), (35, 11), (35, 72)], radius=26, barb=31))

    def keep(i):
        i.line([(56, 90), (56, 68), (84, 40), (84, 12)], FAINT)
        i.arrow([(56, 90), (56, 68), (32, 42), (32, 13)], barb=29)
    left_and_right("keep", keep)

    icon = Icon()
    icon.line([(84, 90), (84, 74), (50, 50), (50, 40)], FAINT)
    icon.arrow([(50, 90), (50, 13)])
    icon.save("merge")

    # Traffic goes round anticlockwise in Vietnam: in from below, out to the right.
    icon = Icon()
    centre, r = (38, 44), 25
    ring = [(centre[0] + r * math.cos(math.radians(a)), centre[1] + r * math.sin(math.radians(a))) for a in range(0, 361, 6)]
    icon.line(ring, FAINT, width=15, radius=0.01)
    icon.line([(38, 91), (38, 69)], width=15)
    icon.line([p for a, p in zip(range(0, 361, 6), ring) if a <= 90], width=15, radius=0.01)
    icon.arrow([(63, 44), (90, 44)], barb=27)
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

    # The rider on the map.
    shutil.rmtree(os.path.join(OUT, "mark"), ignore_errors=True)
    os.makedirs(os.path.join(OUT, "mark"))
    for name, draw in (("arrow", arrow_mark), ("bike", bike_mark), ("car", car_mark), ("dot", dot_mark)):
        mark = Image.new("RGBA", (52 * FINE, 52 * FINE), (0, 0, 0, 0))
        draw(Pen(mark))
        mark.resize((52, 52), Image.LANCZOS).save(os.path.join(OUT, "mark", name + ".png"), optimize=True)

    subprocess.run([sys.executable, os.path.join(HERE, "make_icon.py"), "192", os.path.join(OUT, "logo.png"), "round"], check=True)


main()
