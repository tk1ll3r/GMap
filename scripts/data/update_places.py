#!/usr/bin/env python3
"""Rebuild App/Resources/places.json: fuel, charging and cameras in Vietnam.

    scripts/data/update_places.py [folder]            fetch everything again
    scripts/data/update_places.py --locate [folder]   work out missing positions in cameras.csv

The folder keeps the answers of the server, to use them again.

Everything comes from OpenStreetMap, except the cameras of scripts/data/cameras.csv, which the police has published.
Their positions stand in that file and are looked at on a map once, so that they do not wander. Its columns:
  source    who says so: a key of SOURCES
  kind      speed, red, ai or other
  name      the place, as published
  street, crossing   two streets by their names in OpenStreetMap, to work out where they meet
  at        "lat lon"; a place without it is not in the app
  reach     metres from the point that still count as passing it, for wide junctions (30 when empty)
  limit, heading     km/h, and the direction of the traffic it watches, when known
  note      how the position was found, or why it was not
"""
import csv
import datetime
import json
import math
import pathlib
import re
import sys
import time
import urllib.parse
import urllib.request

SERVERS = ["https://overpass-api.de/api/interpreter", "https://maps.mail.ru/osm/tools/overpass/api/interpreter"]
VIETNAM = 'area["ISO3166-1"="VN"][admin_level=2]->.a;'
HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE.parents[1] / "App/Resources/places.json"
TABLE = HERE / "cameras.csv"
HANOI = "https://tienphong.vn/cong-bo-vi-tri-1837-camera-ai-tai-ha-noi-va-cac-diem-du-kien-lap-them-post1832350.tpo"
# The box holds all streets of the list: south, west, north, east.
SOURCES = {
    "hcm": {"name": "Phòng CSGT TP.HCM, theo báo Tuổi Trẻ", "date": "2025-11-18", "box": "10.72,106.58,10.92,106.80",
            "link": "https://tuoitre.vn/tp-hcm-phat-hien-gan-6-000-nguoi-vuot-den-do-chay-nguoc-chieu-di-sai-lan-duong-bang-camera-ai-2025111813071784.htm"},
    # Both belong to TP.HCM since July 2025. No newer list of their cameras has been found.
    "brvt": {"name": "Công an tỉnh Bà Rịa – Vũng Tàu, theo báo Tuổi Trẻ", "date": "2021-03-11", "box": "10.30,106.95,10.75,107.60",
             "link": "https://tuoitre.vn/89-mat-than-giam-sat-xu-phat-vi-pham-giao-thong-tren-quoc-lo-51-20210311155248344.htm"},
    "tdm": {"name": "Công an TP Thủ Dầu Một, theo báo Tiền Phong", "date": "2023-12-01", "box": "10.92,106.58,11.10,106.75",
            "link": "https://tienphong.vn/tu-1-12-tuyen-duong-nao-o-tp-thu-dau-mot-co-camera-phat-nguoi-post1591758.tpo"},
    "hn": {"name": "Công an TP Hà Nội, theo báo Tiền Phong", "date": "2026-04-02", "box": "20.85,105.45,21.32,106.02", "link": HANOI},
    # Announced in April for July; the police reported them at work from 1 July 2026.
    "hn7": {"name": "Công an TP Hà Nội, đợt lắp tháng 7/2026, theo báo Tiền Phong", "date": "2026-04-02", "box": "20.85,105.45,21.32,106.02", "link": HANOI},
}
KINDS = {"speed", "red", "ai", "other"}
SAME = 30


def metres(a, b):
    return math.hypot((a[0] - b[0]) * 111200, (a[1] - b[1]) * 111200 * math.cos(math.radians(a[0])))


def bearing(a, b):
    east = (b[1] - a[1]) * math.cos(math.radians(a[0]))
    return math.degrees(math.atan2(east, b[0] - a[0])) % 360


def gap(a, b):
    return abs((a - b + 180) % 360 - 180)


def middle(points):
    return tuple(sum(p[i] for p in points) / len(points) for i in (0, 1))


def point(text):
    return tuple(float(x) for x in text.split())


class Answers:
    def __init__(self, folder):
        self.folder = folder

    def ask(self, name, query, least):
        """Fewer answers than `least` mean that the server cut them short: then the old file stays."""
        file = self.folder / f"{name}.json" if self.folder else None
        if file and file.exists():
            return json.loads(file.read_text())["elements"]
        body = urllib.parse.urlencode({"data": f"[out:json][timeout:50];{query}"}).encode()
        for server in SERVERS * 2:
            try:
                request = urllib.request.Request(server, body, {"User-Agent": "DuongDi/1.0"})
                with urllib.request.urlopen(request, timeout=55) as reply:
                    raw = reply.read()
                answer = json.loads(raw)
                if len(answer["elements"]) >= least and not answer.get("remark"):
                    if file:
                        file.write_bytes(raw)
                    return answer["elements"]
                print(f"{name}: only {len(answer['elements'])} from {server}", file=sys.stderr)
            except (OSError, ValueError, KeyError) as error:
                print(f"{name}: {server}: {error}", file=sys.stderr)
            time.sleep(2)
        raise SystemExit(f"{name}: no usable answer; {OUT.name} left unchanged")


# MARK: Fuel and charging

def station(kind, element):
    tags = element.get("tags", {})
    centre = element.get("center", element)
    out = {"k": kind, "a": round(centre["lat"], 6), "o": round(centre["lon"], 6)}
    out["n"] = tags.get("name:vi") or tags.get("name") or tags.get("brand") or tags.get("operator") or ""
    detail = []
    if kind == "charging":
        if tags.get("socket:type2_combo"):
            detail.append("CCS2")
        if tags.get("socket:type2"):
            detail.append("Type 2")
        if tags.get("motorcycle") == "yes" or tags.get("moped") == "yes":
            detail.append("Xe máy điện")
    if tags.get("opening_hours"):
        detail.append("24/7" if tags["opening_hours"] == "24/7" else tags["opening_hours"])
    out["d"] = " · ".join(detail)
    return {k: v for k, v in out.items() if v != ""}


# MARK: Cameras

def watched(relations, nodes):
    """Camera -> (heading of the traffic it watches or None, limit), from the relations of enforcement.

    The tag `direction` of the camera itself is no use: some mappers mean where it looks, others the traffic."""
    found = {}
    for relation in relations:
        roles = {}
        for m in relation["members"]:
            if m["type"] == "node" and m["ref"] in nodes:
                roles.setdefault(m["role"], []).append(m["ref"])
        starts, ends = roles.get("from", []), roles.get("to", [])
        ways = [bearing(nodes[a], nodes[b]) for a, b in zip(starts, ends) if metres(nodes[a], nodes[b]) >= 15] if len(starts) == len(ends) else []
        limit = relation["tags"].get("maxspeed", "")
        for camera in roles.get("device", []):
            old = found.get(camera, ([], ""))
            found[camera] = (old[0] + (ways or [None]), limit if limit.isdigit() else old[1])

    def single(ways):
        if None in ways or any(gap(w, ways[0]) > 45 for w in ways):
            return None  # Both directions, or not known: always warn.
        return round(ways[0])
    return {camera: (single(ways), limit) for camera, (ways, limit) in found.items()}


def mapped(cameras, relations, nodes):
    about = watched(relations, nodes)
    rows = []
    for c in cameras:
        heading, limit = about.get(c["id"], (None, ""))
        own = c.get("tags", {}).get("maxspeed", "")
        rows.append({"k": "camera", "a": round(c["lat"], 6), "o": round(c["lon"], 6), "t": "speed",
                     "d": own if own.isdigit() else limit, "h": heading})
    return rows


def crossings(ways, a, b):
    """The places where two streets meet, each the middle of all their carriageways."""
    def nodes(name):
        return {i: (g["lat"], g["lon"]) for w in ways if plain(w["tags"]["name"]) == plain(name) for i, g in zip(w["nodes"], w["geometry"])}
    first, second = nodes(a), nodes(b)
    points = [first[i] for i in first.keys() & second.keys()]
    if not points and first and second:
        # Joined by a short piece without a name.
        p, q = min(((p, q) for p in first.values() for q in second.values()), key=lambda x: metres(*x))
        points = [middle([p, q])] if metres(p, q) <= 15 else []
    groups = []
    for p in sorted(points):
        near = next((g for g in groups if metres(middle(g), p) < 80), None)
        near.append(p) if near else groups.append([p])
    return [middle(g) for g in groups]


def plain(name):
    return re.sub(r"^(Đường|Phố) (?=\S{2,})", "", name)


def table():
    with open(TABLE, newline="") as f:
        return list(csv.DictReader(f))


def locate(server):
    """Fill in where two streets meet, when they do so at one place only."""
    rows = table()
    for key, source in SOURCES.items():
        open_rows = [r for r in rows if r["source"] == key and not r["at"] and r["street"] and r["crossing"]]
        names = sorted({plain(r[c]) for r in open_rows for c in ("street", "crossing")})
        ways = []
        for i in range(0, len(names), 60):
            some = "|".join(map(re.escape, names[i:i + 60]))
            ways += server.ask(f"streets-{key}-{i // 60}", f'way["highway"]["name"~"^((Đường|Phố) )?({some})$"]({source["box"]});out body geom;', 1)
        for r in open_rows:
            places = crossings(ways, r["street"], r["crossing"])
            if len(places) == 1:
                r["at"] = "{:.6f} {:.6f}".format(*places[0])
            print(r["name"], [tuple(round(x, 6) for x in p) for p in places] or "not found")
    with open(TABLE, "w", newline="") as f:
        out = csv.DictWriter(f, rows[0].keys(), lineterminator="\n")
        out.writeheader()
        out.writerows(rows)


def published(rows, sources):
    out = []
    for r in rows:
        if r["kind"] not in KINDS or r["source"] not in SOURCES or not r["name"]:
            raise SystemExit(f"cameras.csv: {r['name']}: name, kind or source is wrong")
        if not r["at"]:
            continue
        lat, lon = point(r["at"])
        south, west, north, east = map(float, SOURCES[r["source"]]["box"].split(","))
        if not (south <= lat <= north and west <= lon <= east):
            raise SystemExit(f"cameras.csv: {r['name']}: {r['at']} is outside the box of {r['source']}")
        source = {k: SOURCES[r["source"]][k] for k in ("name", "link", "date")}
        if source not in sources:
            sources.append(source)
        out.append({"k": "camera", "a": round(lat, 6), "o": round(lon, 6), "t": r["kind"], "n": r["name"], "d": r["limit"],
                    "h": float(r["heading"]) if r["heading"] else None, "r": int(r["reach"]) if r["reach"] else None, "s": sources.index(source)})
    return out


def merged(rows):
    """One of each camera, the row that says most. Two that watch opposite directions are two.

    One without a heading beside one that has it often stands over the other carriageway:
    together they become one camera that warns both ways."""
    rows = [{k: v for k, v in r.items() if v not in ("", None)} for r in rows]
    kept = []
    for r in sorted(rows, key=lambda r: ("h" not in r, -len(r))):
        near = [q for q in kept if q["t"] == r["t"] and metres((q["a"], q["o"]), (r["a"], r["o"])) <= SAME]
        if "h" in r:
            near = [q for q in near if gap(q["h"], r["h"]) <= 45]
        if not near:
            kept.append(r)
        elif "h" not in r and "h" in near[0] and not any(gap(q["h"], near[0]["h"]) > 135 for q in near[1:] if "h" in q):
            q = near[0]
            del q["h"]
            q["a"], q["o"] = (round(x, 6) for x in middle([(q["a"], q["o"]), (r["a"], r["o"])]))
    return sorted(kept, key=lambda r: (r["a"], r["o"]))


def main():
    arguments = [a for a in sys.argv[1:] if a != "--locate"]
    folder = pathlib.Path(arguments[0]) if arguments else None
    if folder:
        folder.mkdir(parents=True, exist_ok=True)
    server = Answers(folder)
    if "--locate" in sys.argv:
        return locate(server)

    places = []
    for kind, tag, least in (("fuel", "fuel", 4000), ("charging", "charging_station", 300)):
        found = server.ask(kind, f'{VIETNAM}nwr["amenity"="{tag}"](area.a);out center tags;', least)
        places += [station(kind, e) for e in found if "lat" in e or "center" in e]
        print(kind, len(found))
    cameras = server.ask("camera", f'{VIETNAM}node["highway"="speed_camera"](area.a);out;', 30)
    # Two short questions: asked as one, the server takes longer than it allows.
    relations = server.ask("enforcement", f'{VIETNAM}relation["type"="enforcement"](area.a);out body;', 20)
    ids = sorted({m["ref"] for r in relations for m in r["members"] if m["type"] == "node"})
    nodes = {n["id"]: (n["lat"], n["lon"]) for n in server.ask("members", f"node(id:{','.join(map(str, ids))});out skel;", 20)}

    listed, sources = table(), []
    rows = merged(mapped(cameras, relations, nodes) + published(listed, sources))
    print("camera", len(rows), "with a heading", sum("h" in r for r in rows), "published", sum("s" in r for r in rows))
    print("published without a position:", sum(not r["at"] for r in listed), "of", len(listed))
    data = {"date": datetime.date.today().isoformat(), "source": "© OpenStreetMap contributors, ODbL", "sources": sources, "places": places + rows}
    OUT.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")))
    print(OUT, OUT.stat().st_size)


if __name__ == "__main__":
    main()
