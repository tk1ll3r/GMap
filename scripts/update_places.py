#!/usr/bin/env python3
"""Rebuild App/Resources/places.json (fuel, charging, cameras in Vietnam) from OpenStreetMap."""
import datetime
import json
import pathlib
import sys
import time
import urllib.parse
import urllib.request

SERVERS = ["https://overpass-api.de/api/interpreter", "https://maps.mail.ru/osm/tools/overpass/api/interpreter"]
QUERIES = {
    "fuel": 'nwr["amenity"="fuel"](area.a);',
    "charging": 'nwr["amenity"="charging_station"](area.a);',
    "camera": 'node["highway"="speed_camera"](area.a);',
}
# Fewer than this means the server cut the answer short: keep the old file instead.
MINIMUM = {"fuel": 4000, "charging": 300, "camera": 1}
OUT = pathlib.Path(__file__).resolve().parent.parent / "App/Resources/places.json"


def fetch(kind):
    query = f'[out:json][timeout:50];area["ISO3166-1"="VN"][admin_level=2]->.a;({QUERIES[kind]});out center tags;'
    body = urllib.parse.urlencode({"data": query}).encode()
    for server in SERVERS * 2:
        try:
            request = urllib.request.Request(server, body, {"User-Agent": "DuongDi/1.0"})
            with urllib.request.urlopen(request, timeout=55) as reply:
                elements = json.load(reply)["elements"]
            if len(elements) >= MINIMUM[kind]:
                return elements
            print(f"{kind}: only {len(elements)} from {server}", file=sys.stderr)
        except (OSError, ValueError, KeyError) as error:
            print(f"{kind}: {server}: {error}", file=sys.stderr)
        time.sleep(2)
    raise SystemExit(f"{kind}: no usable answer; {OUT.name} left unchanged")


def row(kind, element):
    tags = element.get("tags", {})
    centre = element.get("center", element)
    out = {"k": kind, "a": round(centre["lat"], 6), "o": round(centre["lon"], 6)}
    detail = []
    if kind == "camera":
        if tags.get("maxspeed", "").isdigit():
            detail.append(tags["maxspeed"])
        # OSM: the camera looks towards `direction`; it films traffic going the opposite way or away,
        # so the tag is not reliable enough to silence warnings.
    else:
        out["n"] = tags.get("name:vi") or tags.get("name") or tags.get("brand") or tags.get("operator") or ""
        if kind == "charging":
            if tags.get("socket:type2_combo"):
                detail.append("CCS2")
            if tags.get("socket:type2"):
                detail.append("Type 2")
            if tags.get("motorcycle") == "yes" or tags.get("moped") == "yes":
                detail.append("Xe máy điện")
        if tags.get("opening_hours"):
            detail.append("24/7" if tags["opening_hours"] == "24/7" else tags["opening_hours"])
    if detail:
        out["d"] = " · ".join(detail)
    return {k: v for k, v in out.items() if v != ""}


def main():
    cached = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else None
    places = []
    for kind in QUERIES:
        file = cached / f"{kind}.json" if cached else None
        elements = json.loads(file.read_text())["elements"] if file and file.exists() else fetch(kind)
        rows = [row(kind, e) for e in elements if "lat" in e or "center" in e]
        print(kind, len(rows))
        places += rows
    OUT.parent.mkdir(parents=True, exist_ok=True)
    data = {"date": datetime.date.today().isoformat(), "source": "© OpenStreetMap contributors, ODbL", "places": places}
    OUT.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")))
    print(OUT, OUT.stat().st_size)


main()
