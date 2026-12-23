#!/usr/bin/env python3
"""Tests of update_places.py that need no network."""
import unittest

import update_places as u


def camera(lat=0.0, lon=0.0, **more):
    return {"k": "camera", "a": 10 + lat / 111200, "o": 106 + lon / 109500, "t": "speed", **more}


class Cameras(unittest.TestCase):
    def test_same_camera_twice(self):
        self.assertEqual(len(u.merged([camera(h=90, d="60"), camera(2, h=92), camera(5, 5, h=88)])), 1)
        self.assertEqual(u.merged([camera(h=90), camera(2, h=92, d="60")])[0]["d"], "60")

    def test_opposite_directions_stay_two(self):
        self.assertEqual(len(u.merged([camera(h=90), camera(10, h=270)])), 2)

    def test_unknown_beside_known_warns_both_ways(self):
        one = u.merged([camera(h=0, d="90"), camera(lon=-16, d="90")])
        self.assertEqual(len(one), 1)
        self.assertNotIn("h", one[0])
        self.assertEqual(one[0]["d"], "90")

    def test_unknown_adds_nothing_to_both_known(self):
        self.assertEqual({r.get("h") for r in u.merged([camera(h=0), camera(lon=-16, h=180), camera(lon=-8)])}, {0, 180})

    def test_far_or_other_kind_stays(self):
        self.assertEqual(len(u.merged([camera(), camera(40), camera(2) | {"t": "ai"}])), 3)

    def test_heading_from_the_relation(self):
        def member(ref, role):
            return {"type": "node", "ref": ref, "role": role}
        nodes = {1: (10, 106), 2: (10, 106.001), 3: (10, 106.0005)}
        east = [member(3, "device"), member(1, "from"), member(2, "to")]
        west = [member(3, "device"), member(2, "from"), member(1, "to")]
        self.assertEqual(u.watched([{"tags": {"maxspeed": "60"}, "members": east}], nodes), {3: (90, "60")})
        both = [{"tags": {}, "members": east}, {"tags": {}, "members": west}]
        self.assertEqual(u.watched(both, nodes), {3: (None, "")}, "both ways")
        self.assertEqual(u.watched([{"tags": {}, "members": east[:2]}], nodes), {3: (None, "")}, "half a relation")

    def test_crossings(self):
        def way(name, *nodes):
            return {"tags": {"name": name}, "nodes": [n[0] for n in nodes], "geometry": [{"lat": n[1], "lon": n[2]} for n in nodes]}
        ways = [way("Đường Mận", (1, 10, 106), (2, 10, 106.0002)), way("Đào", (1, 10, 106), (5, 10.1, 106)),
                way("Đào", (2, 10, 106.0002), (6, 10.1, 106)), way("Lê", (7, 10.0001, 106), (8, 10.2, 106)), way("Mận Hậu", (9, 11, 107), (10, 11, 107.1))]
        [middle] = u.crossings(ways, "Mận", "Đào")
        self.assertAlmostEqual(middle[1], 106.0001)
        self.assertEqual(len(u.crossings(ways, "Mận", "Lê")), 1, "joined by a piece without a name")
        self.assertEqual(u.crossings(ways, "Mận", "Mận Hậu"), [])
        self.assertEqual(len(u.crossings(ways + [way("Đào", (11, 10.3, 106)), way("Mận", (11, 10.3, 106))], "Mận", "Đào")), 2, "the same names meet again")

    def test_the_table(self):
        rows, sources = u.table(), []
        out = u.published(rows, sources)
        self.assertEqual(len(out), sum(bool(r["at"]) for r in rows))
        self.assertEqual({s["name"] for s in sources}, {u.SOURCES[r["source"]]["name"] for r in rows if r["at"]})
        self.assertEqual(sum(r["source"] == "hcm" for r in rows if r["at"]), 28, "all that the police of TP.HCM named")
        self.assertTrue(all(r["note"] for r in rows if not r["at"]), "a place without a position says why")
        self.assertLessEqual(len(out) - len(u.merged(out)), 5, "hardly any place twice")
        with self.assertRaises(SystemExit):
            u.published([rows[0] | {"at": "21.0 105.8"}], [])

    def test_names(self):
        self.assertEqual(u.plain("Đường Tô Ký"), "Tô Ký")
        self.assertEqual(u.plain("Đường A"), "Đường A", "a letter alone is no name")


unittest.main()
