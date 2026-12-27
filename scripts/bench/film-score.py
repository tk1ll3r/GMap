#!/usr/bin/env python3
"""How smoothly the Band's map moves in a film of the virtual Band (scripts/band-demo.sh … film.webm "film:60").

film-score.py film.webm [--from S --to S --turn S:S --name X] …   needs numpy and av (pip install av)

A film says when the glass changed, and by how much the map moved and turned. Prints for the whole film, for the turn and for the rest:
how long the map stood still between two changes (median, 95 of 100, longest), how many changes a second, and how far a point
at the edge of the glass jumped each time.
"""
import argparse
import sys

import numpy as np

# The glass of a Band 10 and the part of it with nothing but map: above are clock and limit, below the panel.
WIDTH, HEIGHT = 212, 520


def frames(path):
    import av

    with av.open(path) as film:
        stream = film.streams.video[0]
        for frame in film.decode(stream):
            yield float(frame.pts * stream.time_base), frame.to_ndarray(format="gray")


def shift(a, b):
    """How far `b` has moved against `a`, in pixels, and how sure that is (0 to 1): phase correlation."""
    window = np.hanning(a.shape[0])[:, None] * np.hanning(a.shape[1])[None, :]
    fa, fb = np.fft.rfft2((a - a.mean()) * window), np.fft.rfft2((b - b.mean()) * window)
    cross = fb * np.conj(fa)
    peak = np.fft.irfft2(cross / np.maximum(np.abs(cross), 1e-6), s=a.shape)
    y, x = np.unravel_index(np.argmax(peak), peak.shape)
    return (x - a.shape[1] if x > a.shape[1] // 2 else x), (y - a.shape[0] if y > a.shape[0] // 2 else y), float(peak.max())


def changes(path, box, least, start, end):
    """[time, dx, dy, sure] of every frame on which the map differs from the one before."""
    out, last, first = [], None, None
    x0, y0, x1, y1 = box
    for t, picture in frames(path):
        first = t if first is None else first
        t -= first
        if t < start or t > end:
            continue
        scale = picture.shape[1] / WIDTH
        cut = picture[int(y0 * scale):int(y1 * scale), int(x0 * scale):int(x1 * scale)].astype(np.float32)
        if last is not None:
            differs = np.abs(cut - last)
            # A few pixels always flicker: that is the film, not the Band.
            if (differs > 24).mean() > least:
                out.append((t, *shift(last, cut)))
                last = cut
        else:
            last = cut
    return np.array(out).reshape(-1, 4)


def score(name, c, start, end):
    inside = c[(c[:, 0] >= start) & (c[:, 0] <= end)]
    if len(inside) < 3:
        return print(f"| {name} | {len(inside)} thay đổi, quá ít để đo |")
    waits = np.diff(inside[:, 0]) * 1000
    jumps = np.hypot(inside[1:, 1], inside[1:, 2])
    print(f"| {name} | {len(waits) / (inside[-1, 0] - inside[0, 0]):.1f} | {np.median(waits):.0f} | {np.percentile(waits, 95):.0f} | {waits.max():.0f} | "
          f"{np.median(jumps):.0f} | {np.percentile(jumps, 95):.0f} |")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("films", nargs="+")
    parser.add_argument("--from", dest="start", type=float, default=0)
    parser.add_argument("--to", dest="end", type=float, default=1e9)
    parser.add_argument("--turn", action="append", default=[], help="seconds during which the ride turns, as 17:22")
    parser.add_argument("--box", default="6,150,206,300", help="the part of the glass that is only map: left,top,right,bottom")
    parser.add_argument("--least", type=float, default=0.002, help="the share of pixels that has to change")
    parser.add_argument("--list", action="store_true", help="print every change")
    a = parser.parse_args()
    box = [float(v) for v in a.box.split(",")]
    print("| | lần đổi mỗi giây | đứng p50 (ms) | p95 | lâu nhất | nhảy p50 (điểm ảnh) | p95 |\n|---|---|---|---|---|---|---|")
    for film in a.films:
        name = film.rsplit("/", 1)[-1].rsplit(".", 1)[0]
        c = changes(film, box, a.least, a.start, a.end)
        if a.list:
            for t, x, y, sure in c:
                print(f"{t:8.3f} {x:4.0f} {y:4.0f} {sure:.2f}", file=sys.stderr)
        end = min(a.end, c[-1, 0] if len(c) else 0)
        turns = [tuple(float(v) for v in t.split(":")) for t in a.turn]
        score(name, c, a.start, end)
        for s, e in turns:
            score(f"{name}, rẽ {s:g}-{e:g} s", c, s, e)
        marks = [a.start] + [v for t in turns for v in t] + [end]
        for s, e in zip(marks[::2], marks[1::2]):
            if turns and e - s > 1:
                score(f"{name}, thẳng {s:g}-{e:.0f} s", c, s, e)


if __name__ == "__main__":
    main()
