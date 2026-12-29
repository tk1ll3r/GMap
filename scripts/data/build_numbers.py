#!/usr/bin/env python3
"""House numbers and alleys of TP.HCM for the app: build_numbers.py <work folder> <out.bin> [--test]

scripts/data/build_numbers.sh runs this. Written are, for every street, where its numbers lie and where its alleys go. Streets, alleys and mapped
houses come from OpenStreetMap (ODbL), more house numbers from the places of Overture Maps (CDLA-Permissive-2.0 and CC0): only where an address
lies, not whose it is. The two are worked into one another, so the file is under the ODbL as well.

--test: also <work folder>/test, a file that lacks 1,600 addresses, and those addresses, to measure how near the app comes to them:
    HOUSES=$PWD/build/numbers/test swift test -c release --package-path Core --filter HouseBench

The file: see HouseNumbers.swift, which reads it.
"""
import collections
import heapq
import json
import math
import os
import random
import re
import sys
import unicodedata

OVERTURE = "2026-12-16.0"
# Foursquare's places need a notice of their own; they are one in 200.
SOURCES = ["Overture", "meta", "Microsoft", "AllThePlaces"]
# TP.HCM and what grows into it: west, south, east, north.
BOX = (106.35, 10.55, 107.05, 11.10)

# Places are counted in metres from here.
LON, LAT = 106.7, 10.8
KY = 111195.0
KX = KY * math.cos(math.radians(LAT))


def place(lon, lat):
    return ((lon - LON) * KX, (lat - LAT) * KY)


# MARK: Names and numbers. HouseAddress.swift reads what a rider types the same way.

SHORT = {
    "cmt8": "cach mang thang 8", "cmtt": "cach mang thang 8", "cach mang thang tam": "cach mang thang 8", "xvnt": "xo viet nghe tinh",
    "dbp": "dien bien phu", "nkkn": "nam ky khoi nghia", "ntmk": "nguyen thi minh khai", "ba thang hai": "3 thang 2",
    "3/2": "3 thang 2", "30/4": "30 thang 4", "26/3": "26 thang 3", "2/9": "2 thang 9", "19/5": "19 thang 5",
}
ALLEY = r"(?:hẻm|hem|hẽm|ngõ|ngo|kiệt|h\.)"
PART = r"\d+[a-zđ]{0,2}(?:\s?bis)?"
NUMBER = re.compile(
    rf"^\s*(?:số nhà|số|so|nhà|{ALLEY}(?: số)?)?\s*({PART}(?:\s*[/\\]\s*{PART})*)(?:\s*[-–&+]\s*{PART}(?:/{PART})*)*(?![\w/])[\s,.]*(.*)$", re.I)
AREA = re.compile(r"^(phuong|p|quan|q|xa|huyen|tp|thanh pho|khu|kdc|kp|ap|tang|lau|chung cu|toa nha)\b")


def fold(s):
    s = unicodedata.normalize("NFD", s.lower().replace("đ", "d").replace("ð", "d"))
    return " ".join(re.sub(r"[^a-z0-9/ ]+", " ", "".join(c for c in s if not unicodedata.combining(c))).split())


def street(name):
    k = re.sub(r"^(duong|d|pho|dai lo|dl)\s+(?=\S)", "", fold(name))
    k = re.sub(r"^(ql|quoc lo)\s*", "quoc lo ", k)
    k = re.sub(r"^(tl|tinh lo)\s*", "tinh lo ", k)
    k = re.sub(r"^(hl|huong lo)\s*", "huong lo ", k)
    k = re.sub(r"^so 0*(\d)", r"so \1", k)
    return SHORT.get(k, k)


def spelling(name):
    """As StreetName.clean has it: "Đường" only where the name needs it."""
    name = unicodedata.normalize("NFC", name).replace("\u00d0", "Đ").strip()
    rest = name[6:].strip() if name.lower().startswith("đường ") else ""
    return rest if rest[:1].isupper() and " " in rest and not rest.lower().startswith("số ") else name


def parts(numbers):
    return tuple(re.sub(r"\s", "", p).upper().replace("Đ", "D") for p in re.split(r"[/\\]", numbers))


def address(text):
    """'391/31/9 Trần Hưng Đạo, Quận 5' → (('391', '31', '9'), 'tran hung dao'); None without a number and a street."""
    bits = text.split(",")
    for i in range(min(3, len(bits))):
        m = NUMBER.match(",".join(bits[i:]))
        if not m:
            continue
        path = parts(m.group(1))
        name = m.group(2).strip()
        # "9 Hẻm 391 Trần Hưng Đạo", and "136/34 Hẻm 136 Đường Hậu Giang", which says it twice.
        twice = re.match(rf"^{ALLEY}(?: số)?\s*({PART}(?:/{PART})*)(?![\w/])[\s,]*", name, re.I)
        if twice:
            name = name[twice.end():]
            alley = parts(twice.group(1))
            if path[:len(alley)] != alley:
                path = alley + path
        name = name.split(",")[0]
        key = street(name)
        if key and re.search("[a-z]", key) and not AREA.match(key) and len(path) <= 8:
            return path, key
    return None


def number(part):
    n = int(re.match(r"\d+", part).group())
    return n if 0 < n < 10000 else None


# MARK: Lines

def nearest(p, line):
    """(metres away, metres along, the point) of the place on the line that is nearest to p."""
    best, run = (1e9, 0.0, line[0]), 0.0
    for (ax, ay), (bx, by) in zip(line, line[1:]):
        dx, dy = bx - ax, by - ay
        length = math.hypot(dx, dy)
        t = max(0.0, min(1.0, ((p[0] - ax) * dx + (p[1] - ay) * dy) / length / length)) if length else 0.0
        q = (ax + t * dx, ay + t * dy)
        d = math.dist(p, q)
        if d < best[0]:
            best = (d, run + t * length, q)
        run += length
    return best


def simple(line, room):
    """Fewer points, none of the old ones further than `room` from the new line."""
    if len(line) < 3:
        return line
    far, at = max((nearest(p, [line[0], line[-1]])[0], i) for i, p in enumerate(line[1:-1], 1))
    return [line[0], line[-1]] if far <= room else simple(line[:at + 1], room)[:-1] + simple(line[at:], room)


class Grid:
    def __init__(self, size):
        self.size, self.cells = size, collections.defaultdict(list)

    def add(self, p, v):
        self.cells[int(p[0] // self.size), int(p[1] // self.size)].append((p, v))

    def around(self, p):
        a, b = int(p[0] // self.size), int(p[1] // self.size)
        for i in (a - 1, a, a + 1):
            for j in (b - 1, b, b + 1):
                yield from self.cells.get((i, j), ())


class Street:
    """One street: the pieces of road with this name that belong together. The same name exists in many districts."""

    def __init__(self, key, name, lines):
        self.key, self.name, self.lines = key, name, lines
        self.houses, self.deep, self.alleys, self.areas = [], [], [], collections.Counter()
        xs, ys = [p[0] for l in lines for p in l], [p[1] for l in lines for p in l]
        self.box = (min(xs), min(ys), max(xs), max(ys))

    def away(self, p, room):
        """(metres, point) of the nearest place on the street, if it is within `room`."""
        x0, y0, x1, y1 = self.box
        if p[0] < x0 - room or p[0] > x1 + room or p[1] < y0 - room or p[1] > y1 + room:
            return None
        d, _, q = min((nearest(p, l) for l in self.lines), key=lambda v: v[0])
        return (d, q) if d <= room else None


def pieces(ways, gap):
    """Lists of ways that share a point or come within `gap` metres of each other."""
    root = list(range(len(ways)))

    def find(i):
        while root[i] != i:
            root[i] = root[root[i]]
            i = root[i]
        return i
    seen, grid = {}, Grid(gap)
    for i, way in enumerate(ways):
        # Long ways have few points: some more in between.
        for (r, p), (_, q) in zip(way, way[1:] + way[-1:]):
            if r in seen:
                root[find(i)] = find(seen[r])
            seen[r] = i
            for s in range(1 + int(math.dist(p, q) / gap)):
                f = s / (1 + int(math.dist(p, q) / gap))
                m = (p[0] + (q[0] - p[0]) * f, p[1] + (q[1] - p[1]) * f)
                for o, j in grid.around(m):
                    if find(i) != find(j) and math.dist(m, o) < gap:
                        root[find(i)] = find(j)
                grid.add(m, i)
    out = collections.defaultdict(list)
    for i, way in enumerate(ways):
        out[find(i)].append(way)
    return list(out.values())


def way_in(ways, start):
    """From the point `start` to the farthest one of the alley, along the shortest way."""
    graph, spot = collections.defaultdict(list), {}
    for way in ways:
        for (r, p), (s, q) in zip(way, way[1:]):
            d = math.dist(p, q)
            graph[r].append((s, d))
            graph[s].append((r, d))
            spot[r], spot[s] = p, q
    far, back, heap = {start: 0.0}, {}, [(0.0, start)]
    while heap:
        d, r = heapq.heappop(heap)
        if d > far[r]:
            continue
        for s, w in graph[r]:
            if d + w < far.get(s, 1e18):
                far[s], back[s] = d + w, r
                heapq.heappush(heap, (d + w, s))
    end = max(far, key=far.get)
    line = [end]
    while line[-1] != start:
        line.append(back[line[-1]])
    return [spot[r] for r in reversed(line)]


# MARK: Reading

def gather_streets(pbf, out):
    import osmium

    def inside(x, y):
        return BOX[0] <= x <= BOX[2] and BOX[1] <= y <= BOX[3]
    ways, houses = [], []
    for o in osmium.FileProcessor(pbf, osmium.osm.NODE | osmium.osm.WAY).with_locations("flex_mem").with_filter(osmium.filter.EmptyTagFilter()) \
            .with_filter(osmium.filter.KeyFilter("highway", "addr:housenumber")):
        tags = o.tags
        if o.is_node():
            if "addr:housenumber" in tags and inside(o.lon, o.lat):
                houses.append([tags["addr:housenumber"], tags.get("addr:street", ""), round(o.lon, 6), round(o.lat, 6)])
            continue
        try:
            line = [(n.ref, round(n.lon, 6), round(n.lat, 6)) for n in o.nodes]
        except osmium.InvalidLocationError:
            continue
        if not any(inside(x, y) for _, x, y in line):
            continue
        if "addr:housenumber" in tags:
            xs, ys = [p[1] for p in line], [p[2] for p in line]
            houses.append([tags["addr:housenumber"], tags.get("addr:street", ""), round((min(xs) + max(xs)) / 2, 6), round((min(ys) + max(ys)) / 2, 6)])
        if "highway" in tags:
            ways.append([tags["highway"], tags.get("name", ""), [tags[k] for k in ("alt_name", "old_name", "loc_name", "name:vi", "official_name") if k in tags], line])
    json.dump({"ways": ways, "houses": houses}, open(out, "w"), ensure_ascii=False)


def gather_places(out):
    import duckdb
    d = duckdb.connect()
    d.execute("INSTALL httpfs; LOAD httpfs; SET s3_region='us-west-2'; SET memory_limit='3GB'; SET threads=4;")
    d.execute(f"""COPY (
        SELECT id, (bbox.xmin + bbox.xmax) / 2 AS lon, (bbox.ymin + bbox.ymax) / 2 AS lat, addresses[1].freeform AS address, addresses[1].locality AS locality
        FROM read_parquet('s3://overturemaps-us-west-2/release/{OVERTURE}/theme=places/type=place/*.parquet')
        WHERE bbox.xmin BETWEEN {BOX[0]} AND {BOX[2]} AND bbox.ymin BETWEEN {BOX[1]} AND {BOX[3]} AND addresses[1].freeform IS NOT NULL
          AND list_has_all({SOURCES}, list_transform(sources, lambda s: s.dataset)) ORDER BY id
    ) TO '{out}' (FORMAT parquet)""")


def read_places(file):
    import duckdb
    return duckdb.connect().execute(f"SELECT address, lon, lat, locality FROM '{file}'").fetchall()


def read(streets_file, places_file, held):
    data = json.load(open(streets_file))
    names, ways, alleys, bare, at_node = collections.defaultdict(collections.Counter), collections.defaultdict(list), collections.defaultdict(list), [], collections.defaultdict(set)
    for kind, name, others, points in data["ways"]:
        if not name or kind in ("construction", "proposed", "platform", "corridor") or len(points) < 2:
            continue
        way = [(r, place(x, y)) for r, x, y in points]
        if re.match(rf"^\s*{ALLEY}\b", name, re.I):
            a = address(name)
            alone = re.match(rf"^\s*{ALLEY}(?: số)?\s*({PART}(?:\s*/\s*{PART})*)\s*$", name, re.I)
            if a:
                alleys[a[1]].append((a[0], way))
            elif alone:
                bare.append((parts(alone.group(1)), way))
            continue
        key = street(name)
        names[key][spelling(name)] += 1
        for k in {key} | {street(o) for o in others}:
            ways[k].append(way)
            for r, _ in way:
                at_node[r].add(k)
    # An alley without the name of its street belongs to the one that it joins.
    for path, way in bare:
        joined = {k for r, _ in way for k in at_node.get(r, ())}
        if len(joined) == 1:
            alleys[joined.pop()].append((path, way))
    houses = []
    for n, s, x, y in data["houses"]:
        a = address(f"{n} {s}") if s else None
        if a and a not in held:
            houses.append((a[0], a[1], place(x, y), None, True))
    for text, x, y, area in read_places(places_file):
        a = address(text)
        if a and a not in held:
            houses.append((a[0], a[1], place(x, y), area, False))
    return names, ways, alleys, houses, at_node


# MARK: Working out

def assemble(names, ways, alleys, houses, at_node):
    streets = collections.defaultdict(list)
    for key, list_ in ways.items():
        # A name that only stands beside the usual one has no spelling of its own.
        name = names[key].most_common(1)[0][0] if names.get(key) else None
        for piece in pieces(list_, 150):
            streets[key].append(Street(key, name, [[p for _, p in w] for w in piece]))
    for path, key, p, area, mapped in houses:
        n = number(path[0])
        if n is None:
            continue
        room = 45 if len(path) == 1 else 600
        c = [(v, s) for s in streets.get(key, ()) for v in [s.away(p, room)] if v]
        if not c:
            continue
        (_, on), s = min(c, key=lambda v: v[0][0])
        if len(path) == 1:
            s.houses.append((n, on, p))
        else:
            s.deep.append((path, p, mapped))
        if area:
            s.areas[area] += 1
    for key, list_ in alleys.items():
        by = collections.defaultdict(list)
        for path, way in list_:
            by[path].append(way)
        done = collections.defaultdict(list)
        for path in sorted(by, key=len):
            for piece in pieces(by[path], 60):
                spots = {r: p for w in piece for r, p in w}
                parents = [a for k in range(len(path) - 1, 0, -1) for a in done.get(path[:k], ())]
                start = next((r for a in parents for r in a[1] if r in spots), None) or next((r for r in spots if key in at_node.get(r, ())), None)
                if start is None:
                    # It touches neither street nor parent: the end that lies nearer to one of them.
                    lines = [[p for p in a[1].values()] for a in parents] or [l for s in streets.get(key, ()) for l in s.lines]
                    ends = {r for w in piece for r in (w[0][0], w[-1][0])}
                    c = [(min(nearest(spots[r], l)[0] for l in lines if len(l) > 1), r) for r in ends if any(len(l) > 1 for l in lines)]
                    if not c or min(c)[0] > 120:
                        continue
                    start = min(c)[1]
                line = way_in(piece, start)
                done[path].append((line, spots))
                c = [(v[0], i) for i, s in enumerate(streets.get(key, ())) for v in [s.away(line[0], 1500)] if v]
                if c:
                    streets[key][min(c)[1]].alleys.append((path, line))
    return streets


def middle(list_):
    return sorted(list_)[len(list_) // 2]


def anchors(s):
    """[odd, even]: numbers and their places on the street, thinned out; and on which side the odd ones stand (1 left, 2 right of the way up, 0 unknown)."""
    out, votes, voters = [], 0, 0
    for parity in (1, 0):
        by = collections.defaultdict(list)
        for n, on, p in s.houses:
            if n % 2 == parity:
                by[n].append((on, p))
        row = [(n, (middle([v[0][0] for v in l]), middle([v[0][1] for v in l])), l) for n, l in sorted(by.items())]
        # A house whose neighbours all say something else is wrong.
        keep = []
        for i, (n, on, l) in enumerate(row):
            near = [q for m, q, _ in row[max(0, i - 3):i + 4] if m != n and abs(m - n) <= 40]
            if len(near) >= 2 and math.dist(on, (middle([q[0] for q in near]), middle([q[1] for q in near]))) < 60 + 4 * 12:
                keep.append((n, on, l))
        thin = []
        for n, on, l in keep:
            if thin and n != keep[-1][0] and math.dist(thin[-1][1], on) < 25:
                continue
            thin.append((n, on))
        out.append(thin)
        for (n, on, l), (m, to, _) in zip(keep, keep[4:]):
            dx, dy = to[0] - on[0], to[1] - on[1]
            if 15 < math.hypot(dx, dy) < 200:
                for _, p in l:
                    side = dx * (p[1] - on[1]) - dy * (p[0] - on[0])
                    votes += (1 if side > 0 else -1) * (1 if parity else -1)
                    voters += 1
    # The wrong side is worse than none: three of four houses have to agree.
    return out, 0 if abs(votes) < max(6, voters / 2) else 1 if votes > 0 else 2


def unseen(s):
    """Alleys that only house numbers speak of: their middle, when the houses agree."""
    known, by = {path for path, _ in s.alleys}, collections.defaultdict(list)
    for path, p, _ in s.deep:
        for k in range(1, len(path)):
            if path[:k] not in known:
                by[path[:k]].append(p)
    for path, list_ in by.items():
        if len(set(list_)) < 2:
            continue
        m = (middle([p[0] for p in list_]), middle([p[1] for p in list_]))
        if middle([math.dist(p, m) for p in list_]) < 60:
            yield path, [m]


# A house stands about so many metres into its alley: some for the way to the first one, some for each number. HouseNumbers.swift has the same.
FIRST, EACH = 25.0, 2.3


def inside(line, houses):
    """[(number, metres along the line)] of the houses of one alley: those that somebody mapped, and those that two neighbours agree with."""
    by = collections.defaultdict(lambda: ([], []))
    for n, p, mapped in houses:
        away, along, _ = nearest(p, line)
        if away <= 45:
            by[n][0 if mapped else 1].append(along)
    row, keep = [(n, middle(a or b), bool(a)) for n, (a, b) in sorted(by.items())], []
    for i, (n, along, mapped) in enumerate(row):
        near = [a + EACH * (n - m) for m, a, _ in row[max(0, i - 3):i + 4] if m != n and abs(m - n) <= 40]
        if mapped or len(near) >= 2 and abs(along - middle(near)) <= 60:
            # What lies on the way between its neighbours anyway need not be written.
            if len(keep) > 1 and keep[-1][0] - keep[-2][0] and abs(keep[-2][1] + (along - keep[-2][1]) * (keep[-1][0] - keep[-2][0]) / (n - keep[-2][0]) - keep[-1][1]) < 5:
                keep.pop()
            keep.append((n, along))
    return keep


# MARK: Writing

class Out:
    def __init__(self):
        self.b = bytearray()

    def u(self, v):
        assert v >= 0
        while v > 127:
            self.b.append(v & 127 | 128)
            v >>= 7
        self.b.append(v)

    def i(self, v):
        self.u(v << 1 if v >= 0 else (-v << 1) - 1)

    def text(self, s):
        d = s.encode()
        self.u(len(d))
        self.b += d

    def part(self, p):
        m = re.match(r"(\d+)(.*)$", p)
        self.u(int(m.group(1)) * 2 + (1 if m.group(2) else 0))
        if m.group(2):
            self.text(m.group(2))


def write(streets, path, day):
    out = Out()
    out.b += b"GNSN\x01"
    out.text(day)
    areas = sorted({s.areas.most_common(1)[0][0] for l in streets.values() for s in l if s.areas})
    out.u(len(areas))
    for a in areas:
        out.text(a)
    rows = []
    for list_ in streets.values():
        for s in list_:
            if not s.name:
                continue
            (odd, even), side = anchors(s)
            alleys = {}
            for p, line in s.alleys:
                # The longest piece of the same name counts.
                if p not in alleys or sum(map(math.dist, line, line[1:])) > sum(map(math.dist, alleys[p], alleys[p][1:])):
                    alleys[p] = line
            for p, line in unseen(s):
                alleys.setdefault(p, line)
            if odd or even or alleys:
                rows.append((s, odd, even, side, alleys))
    rows.sort(key=lambda r: (r[0].name, r[0].box))
    size, known = collections.Counter(), 0
    out.u(len(rows))
    before = None
    for s, odd, even, side, alleys in rows:
        at = len(out.b)
        out.text("" if s.name == before else s.name)
        before = s.name
        x, y = round((s.box[0] + s.box[2]) / 2), round((s.box[1] + s.box[3]) / 2)
        out.u(areas.index(s.areas.most_common(1)[0][0]) + 1 if s.areas else 0)
        out.i(x)
        out.i(y)
        out.u(side)
        size["tên đường"] += len(out.b) - at
        at = len(out.b)
        for row in (odd, even):
            out.u(len(row))
            n, px, py = 0, x, y
            for m, q in row:
                qx, qy = round(q[0]), round(q[1])
                out.u(m - n)
                out.i(qx - px)
                out.i(qy - py)
                n, px, py = m, qx, qy
        size["mốc số nhà"] += len(out.b) - at
        at = len(out.b)
        out.u(len(alleys))
        homes = collections.defaultdict(list)
        for p, q, mapped in s.deep:
            if number(p[-1]):
                homes[p[:-1]].append((number(p[-1]), q, mapped))
        last, spot = (), {(): (x, y)}
        for p in sorted(alleys, key=lambda p: [(int(re.match(r"\d+", q).group()), q) for q in p]):
            same = 0
            while same < min(len(last), len(p)) and last[same] == p[same]:
                same += 1
            out.u(same)
            out.u(len(p) - same)
            for q in p[same:]:
                out.part(q)
            line = simple(alleys[p], 8)
            out.u(len(line))
            k = len(p) - 1
            while p[:k] not in spot:
                k -= 1
            px, py = spot[p[:k]]
            for j, q in enumerate(line):
                qx, qy = round(q[0]), round(q[1])
                out.i(qx - px)
                out.i(qy - py)
                px, py = qx, qy
                if j == 0:
                    spot[p] = (qx, qy)
            last = p
            row = inside(line, homes.get(p, ())) if len(line) > 1 else []
            known += len(row)
            out.u(len(row))
            n, m = 0, 0
            for k, along in row:
                out.u(k - n)
                out.i(round(along) - m)
                n, m = k, round(along)
        size["hẻm"] += len(out.b) - at
    open(path, "wb").write(out.b)
    print(f"{len(rows)} đường, {sum(len(r[1]) + len(r[2]) for r in rows)} mốc số nhà, {sum(len(r[4]) for r in rows)} hẻm, "
          f"trong đó {sum(len(l) == 1 for r in rows for l in r[4].values())} hẻm chỉ biết qua số nhà, {known} mốc trong hẻm; {len(out.b) / 1024:.0f} KB:",
          ", ".join(f"{k} {v / 1024:.0f} KB" for k, v in size.items()))


# MARK: Measuring

def hold_out(streets_file, places_file, folder):
    """Addresses of the middle of the city that the file will not know: 500 in alleys and 500 at the street from Overture, 300 and 300 from
    OpenStreetMap. Only such as lie near a street of their name: the others are wrong themselves. And riders who pass the ones at the street."""
    data, lines = json.load(open(streets_file)), collections.defaultdict(list)
    for _, name, others, points in data["ways"]:
        if name and len(points) > 1:
            for k in {street(name)} | {street(o) for o in others}:
                lines[k].append([place(x, y) for _, x, y in points])
    middle_ = [106.55, 10.68, 106.85, 10.92]
    lists = {"overture": (read_places(places_file), 500), "osm": ([(f"{n} {s}", x, y, None) for n, s, x, y in data["houses"] if s], 300)}
    random.seed(20261225)
    held, passing, seen = [], [], set()
    for source, (rows, size) in lists.items():
        rows = [r for r in rows if middle_[0] < r[1] < middle_[2] and middle_[1] < r[2] < middle_[3]]
        random.shuffle(rows)
        for deep in (True, False):
            n = 0
            for text, x, y, area in rows:
                a = address(text)
                if not a or a in seen or (len(a[0]) > 1) != deep or number(a[0][0]) is None:
                    continue
                seen.add(a)
                p = place(x, y)
                near = min((nearest(p, l) + (l,) for l in lines.get(a[1], ())), key=lambda v: v[0], default=None)
                if not near or near[0] > (600 if deep else 60):
                    continue
                held.append({"text": text, "path": a[0], "street": a[1], "lon": x, "lat": y, "area": area, "source": source})
                n += 1
                if not deep:
                    passing += riders(held[-1], p, near[3])
                if n == size:
                    break
    os.makedirs(folder, exist_ok=True)
    json.dump(held, open(f"{folder}/held.json", "w"), ensure_ascii=False)
    json.dump(passing, open(f"{folder}/passing.json", "w"), ensure_ascii=False)
    return {(h["path"], h["street"]) for h in held}


def riders(house, p, line):
    """One beside the house and one 150 m before it, in both directions."""
    def spot(l, m):
        for (ax, ay), (bx, by) in zip(l, l[1:]):
            d = math.dist((ax, ay), (bx, by))
            if d >= m and d:
                return [(ax + (bx - ax) * m / d) / KX + LON, (ay + (by - ay) * m / d) / KY + LAT, math.degrees(math.atan2(bx - ax, by - ay)) % 360]
            m -= d
    for l in (line, line[::-1]):
        away, along, q = nearest(p, l)
        here = spot(l, along)
        if here:
            turn = math.radians(here[2])
            yield {"text": house["text"], "source": house["source"], "number": number(house["path"][0]), "lon": house["lon"], "lat": house["lat"], "from": away,
                   "right": (p[0] - q[0]) * math.cos(turn) - (p[1] - q[1]) * math.sin(turn) > 0, "at": here, "before": spot(l, along - 150) if along > 150 else None}


if __name__ == "__main__":
    work, out_file = sys.argv[1:3]
    streets_file, places_file, day = f"{work}/streets.json", f"{work}/places.parquet", OVERTURE.split(".")[0]
    if not os.path.exists(streets_file):
        gather_streets(f"{work}/vietnam.osm.pbf", streets_file)
    if not os.path.exists(places_file):
        gather_places(places_file)
    write(assemble(*read(streets_file, places_file, set())), out_file, day)
    if "--test" in sys.argv:
        write(assemble(*read(streets_file, places_file, hold_out(streets_file, places_file, f"{work}/test"))), f"{work}/test/numbers.bin", day)
