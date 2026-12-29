#!/usr/bin/env python3
"""Rebuild Core/Sources/NavCore/Resources/expressways.json: the stretches of expressway in Vietnam that motorbikes may use, from OpenStreetMap.

    scripts/data/update_expressways.py [answer.json]

A closed expressway carries no mark on the map, an open one says motorcycle=yes. The route engines cannot tell the two apart."""
import datetime
import json
import math
import pathlib
import sys
import time
import urllib.parse
import urllib.request

SERVERS = ["https://overpass-api.de/api/interpreter", "https://overpass.private.coffee/api/interpreter", "https://maps.mail.ru/osm/tools/overpass/api/interpreter"]
QUERY = '[out:json][timeout:50];way["highway"="motorway"]["motorcycle"~"^(yes|designated|permissive|official)$"](8.0,102.0,23.5,109.7);out tags geom;'
# Metres by which a line may be off after its needless points are gone.
TOLERANCE = 8
# Fewer ways than this means the server cut the answer short: keep the old file instead.
MINIMUM = 150
OUT = pathlib.Path(__file__).resolve().parents[2] / "Core/Sources/NavCore/Resources/expressways.json"


def fetch():
    body = urllib.parse.urlencode({"data": QUERY}).encode()
    for server in SERVERS * 2:
        try:
            with urllib.request.urlopen(urllib.request.Request(server, body, {"User-Agent": "DuongDi/1.0"}), timeout=55) as reply:
                return json.load(reply)["elements"]
        except (OSError, ValueError, KeyError) as error:
            print(f"{server}: {error}", file=sys.stderr)
        time.sleep(2)
    raise SystemExit(f"no usable answer; {OUT.name} left unchanged")


def join(ways):
    """Pieces that follow each other become one line."""
    starts = {}
    for way in ways:
        starts.setdefault(way[0], []).append(way)
    ends = {way[-1] for way in ways}
    used, lines = set(), []
    for way in sorted(ways, key=lambda w: w[0] in ends):
        if id(way) in used:
            continue
        used.add(id(way))
        line = list(way)
        while True:
            after = next((w for w in starts.get(line[-1], []) if id(w) not in used), None)
            if after is None:
                break
            used.add(id(after))
            line += after[1:]
        lines.append(line)
    return lines


def thin(line):
    """Douglas-Peucker."""
    if len(line) < 3:
        return line
    a, b = line[0], line[-1]
    east = math.cos(math.radians(a[0])) * 111195
    dx, dy = (b[1] - a[1]) * east, (b[0] - a[0]) * 111195
    square, worst, at = dx * dx + dy * dy, 0, 0
    for i in range(1, len(line) - 1):
        x, y = (line[i][1] - a[1]) * east, (line[i][0] - a[0]) * 111195
        t = min(max((x * dx + y * dy) / square, 0), 1) if square else 0
        off = math.hypot(x - t * dx, y - t * dy)
        if off > worst:
            worst, at = off, i
    return thin(line[:at + 1])[:-1] + thin(line[at:]) if worst > TOLERANCE else [a, b]


def encode(line):
    """Google's encoded polyline with six decimals, as the app reads it from Valhalla."""
    out, last = "", (0, 0)
    for point in line:
        now = tuple(round(v * 1e6) for v in point)
        for a, b in zip(now, last):
            v = ~((a - b) << 1) if a < b else (a - b) << 1
            while v >= 32:
                out += chr((32 | v & 31) + 63)
                v >>= 5
            out += chr(v + 63)
        last = now
    return out


def main():
    elements = json.loads(pathlib.Path(sys.argv[1]).read_text()) if len(sys.argv) > 1 else fetch()
    elements = elements["elements"] if isinstance(elements, dict) else elements
    ways = [[(p["lat"], p["lon"]) for p in e["geometry"]] for e in elements if len(e.get("geometry", [])) > 1]
    if len(ways) < MINIMUM:
        raise SystemExit(f"only {len(ways)} ways; {OUT.name} left unchanged")
    lines = [thin(line) for line in join(ways)]
    data = {"date": datetime.date.today().isoformat(), "source": "© OpenStreetMap contributors, ODbL", "open": [encode(line) for line in lines]}
    OUT.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")))
    print(OUT, f"{len(ways)} ways, {len(lines)} lines, {sum(map(len, lines))} points, {OUT.stat().st_size} bytes")


main()
