#!/usr/bin/env python3
"""Rebuild App/Resources/signs.json: turn bans, level crossings and speed bumps in Vietnam, from OpenStreetMap.

    scripts/data/update_signs.py [folder]

The folder keeps the answers of the server, to use them again.

Turn bans are only worth telling to the traffic they are meant for. So each one stands where the road it comes from meets the
junction, with the direction of that road, the vehicles that have to obey it and the hours when it counts. Bans that follow from
other rules and have no sign of their own (implicit=yes) are left out."""
import collections
import datetime
import json
import pathlib
import re
import sys

from update_places import VIETNAM, Answers, bearing, gap, metres

OUT = pathlib.Path(__file__).resolve().parents[2] / "App/Resources/signs.json"
KINDS = {"no_left_turn": "noLeft", "no_right_turn": "noRight", "no_straight_on": "noStraight", "no_u_turn": "noUTurn",
         "only_left_turn": "onlyLeft", "only_right_turn": "onlyRight", "only_straight_on": "onlyStraight"}
BUMPS = {"bump", "hump", "table", "cushion", "rumble_strip"}
MOTORBIKE, CAR, MOPED = 1, 2, 4
ALL = MOTORBIKE | CAR | MOPED
# What a ban names, and what it spares: "trừ xe máy" on a sign means mopeds too.
NAMED = {"motor_vehicle": ALL, "motorcycle": MOTORBIKE, "motorcar": CAR, "car": CAR, "moped": MOPED}
SPARED = {"motor_vehicle": ALL, "motorcycle": MOTORBIKE | MOPED, "motorcar": CAR, "car": CAR, "moped": MOPED, "mofa": MOPED}
DAYS = ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
EVERY_DAY = 127


def days(text):
    """Bits of "Mo-Fr,Su"; None when it is something else."""
    bits = 0
    for part in text.split(","):
        ends = [DAYS.index(d) if d in DAYS else None for d in part.split("-")]
        if part == "PH":
            continue
        if None in ends or len(ends) > 2:
            return None
        day = ends[0]
        bits |= 1 << day
        while day != ends[-1]:
            day = (day + 1) % 7
            bits |= 1 << day
    return bits


def hours(text):
    """[[days, from, to], …] in minutes after midnight, from "Mo-Fr 06:00-08:00,16:00-18:00; Su off". None when it asks for anything else."""
    spans = []
    for rule in re.split(r"\s*;\s*", text.strip()):
        rule = re.sub(r"\s*,\s*", ",", rule.strip())
        if not rule:
            continue
        found = re.fullmatch(r"([A-Z][A-Za-z,\-]*)?\s*([\d:,\-]*)\s*(off)?", rule)
        on = days(found[1]) if found and found[1] else EVERY_DAY
        if not found or on is None or not (found[1] or found[2]):
            return None
        if found[3]:
            if found[2]:
                return None
            spans = [[d & ~on, a, b] for d, a, b in spans if d & ~on]
            continue
        if not on:
            continue
        for span in (found[2] or "00:00-24:00").split(","):
            time = re.fullmatch(r"(\d\d?):(\d\d)-(\d\d?):(\d\d)", span)
            if not time:
                return None
            a, b = int(time[1]) * 60 + int(time[2]), int(time[3]) * 60 + int(time[4])
            if a > 1440 or b > 1440:
                return None
            spans.append([on, a, 1440 if b == 1439 else b])
    return spans or None


def bans(tags):
    """{(kind, hours)}: vehicles, of one restriction."""
    spared = 0
    for name in re.split(r"[;,]\s*", tags.get("except", "")):
        spared |= SPARED.get(name.strip(), 0)
    found = collections.Counter()
    for key, value in tags.items():
        parts = key.split(":")
        if parts[0] != "restriction" or tags.get("implicit") == "yes":
            continue
        modes = [p for p in parts[1:] if p != "conditional"]
        who = (NAMED.get(modes[0], 0) if modes else ALL) & ~spared
        if not who:
            continue
        if "conditional" not in parts and "@" not in value:
            if value in KINDS:
                found[KINDS[value], ()] |= who
            continue
        for kind, inside, bare in re.findall(r"(\w+)\s*@\s*(?:\(([^)]*)\)|([^;()]+))", value):
            when = hours(inside or bare)
            if kind in KINDS and when:
                found[KINDS[kind], tuple(map(tuple, when))] |= who
    # What always counts needs no hours.
    for kind, when in list(found):
        if when:
            found[kind, when] &= ~found.get((kind, ()), 0)
    return {k: who for k, who in found.items() if who}


def place(relation):
    """Where the road that the ban is for reaches the junction, and its direction there."""
    line = [[(p["lat"], p["lon"]) for p in m.get("geometry") or [] if p] for m in relation["members"] if m["role"] == "from" and m["type"] == "way"]
    via = [m for m in relation["members"] if m["role"] == "via"]
    if len(line) != 1 or len(line[0]) < 2 or not via:
        return None
    line = line[0]
    ends = {(m["lat"], m["lon"]) for m in via if m["type"] == "node" and "lat" in m}
    ends |= {(p["lat"], p["lon"]) for m in via if m["type"] == "way" for p in m.get("geometry") or [] if p}
    if line[0] in ends and line[-1] not in ends:
        line = line[::-1]
    elif line[-1] not in ends or line[0] in ends:
        # In the middle of its road, or at both ends: nobody can tell who is meant.
        return None
    # The last metres count: a road may bend on its way.
    before = next((p for p in reversed(line) if metres(p, line[-1]) >= 15), line[0])
    return line[-1], round(bearing(before, line[-1])) % 360


def turns(relations):
    rows = collections.defaultdict(list)
    for relation in relations:
        there = place(relation)
        if not there:
            continue
        at, heading = there
        for (kind, when), who in bans(relation["tags"]).items():
            # One sign for all the roads that it closes.
            same = next((r for r in rows[kind] if r[0] == at and gap(r[1], heading) < 20 and r[3] == when), None)
            if same:
                same[2] |= who
            else:
                rows[kind].append([at, heading, who, when])
    return {kind: [[round(at[0], 5), round(at[1], 5), heading, who, *map(list, when)] for at, heading, who, when in found] for kind, found in rows.items()}


def bumps(nodes, ways):
    """Those with a direction are only felt by one side of the road."""
    rows = []
    for node in nodes:
        at, way = (node["lat"], node["lon"]), node["tags"].get("direction")
        heading = None
        if way in ("forward", "backward"):
            for line in ways.get(at, []):
                i = line.index(at)
                a, b = (line[i - 1], at) if i else (at, line[i + 1])
                heading = round(bearing(a, b) + (180 if way == "backward" else 0)) % 360
        rows.append([round(at[0], 5), round(at[1], 5)] + ([heading] if heading is not None else []))
    return rows


def main(folder):
    answers = Answers(folder)
    # Fewer than these mean that the server cut the answer short.
    relations = answers.ask("bans", f'{VIETNAM}rel["type"="restriction"](area.a);out geom;', 3000)
    crossings = answers.ask("crossings", f'{VIETNAM}node["railway"="level_crossing"](area.a);out;', 5000)
    calming = answers.ask("calming", f'{VIETNAM}node["traffic_calming"](area.a);out;', 5000)
    lines = answers.ask("lines", f'{VIETNAM}node["traffic_calming"]["direction"~"^(forward|backward)$"](area.a);way(bn)["highway"];out geom;', 100)
    ways = collections.defaultdict(list)
    for way in lines:
        line = [(p["lat"], p["lon"]) for p in way["geometry"]]
        for p in line:
            ways[p].append(line)
    signs = turns(relations)
    signs["rail"] = [[round(n["lat"], 5), round(n["lon"], 5)] for n in crossings]
    signs["bump"] = bumps([n for n in calming if n["tags"]["traffic_calming"] in BUMPS], ways)
    signs = {kind: sorted(rows, key=lambda r: r[:2]) for kind, rows in sorted(signs.items())}
    OUT.write_text(json.dumps({"date": datetime.date.today().isoformat(), "signs": signs}, separators=(",", ":")) + "\n")
    print(f"{OUT.name}: " + ", ".join(f"{len(rows)} {kind}" for kind, rows in signs.items()) + f", {OUT.stat().st_size // 1024} KB")


if __name__ == "__main__":
    main(pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else None)
