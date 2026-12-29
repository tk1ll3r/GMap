#!/usr/bin/env python3
"""Tests of update_signs.py: python3 scripts/data/test_signs.py"""
import unittest

import update_signs as s


def member(role, *points, kind="way"):
    if kind == "node":
        return {"type": "node", "role": role, "ref": 1, "lat": points[0][0], "lon": points[0][1]}
    return {"type": "way", "role": role, "ref": 1, "geometry": [{"lat": a, "lon": o} for a, o in points]}


J, WEST, EAST, NORTH = (10.8, 106.7), (10.8, 106.699), (10.8, 106.701), (10.801, 106.7)


class Hours(unittest.TestCase):
    def test_times(self):
        self.assertEqual(s.hours("06:00-22:00"), [[127, 360, 1320]])
        self.assertEqual(s.hours("06:00-09:00, 16:00-19:30"), [[127, 360, 540], [127, 960, 1170]])
        self.assertEqual(s.hours("22:00-05:00"), [[127, 1320, 300]])

    def test_days(self):
        self.assertEqual(s.hours("Mo-Fr 06:00-09:00"), [[31, 360, 540]])
        self.assertEqual(s.hours("Fr 19:00-23:59; Sa-Su 00:00-23:59"), [[16, 1140, 1440], [96, 0, 1440]])
        self.assertEqual(s.hours("Sa-Mo"), [[97, 0, 1440]])
        self.assertEqual(s.hours("06:00-22:00; Su off"), [[63, 360, 1320]])
        self.assertEqual(s.hours("Mo-Fr 06:00-07:00; PH off"), [[31, 360, 420]])

    def test_other_conditions(self):
        for text in ["weight > 7.5", "06:00-22:00 AND weight>2.5", "sunset-sunrise", "", "30:00-31:00"]:
            self.assertIsNone(s.hours(text), text)


class Bans(unittest.TestCase):
    def test_vehicles(self):
        self.assertEqual(s.bans({"restriction": "no_left_turn"}), {("noLeft", ()): 7})
        self.assertEqual(s.bans({"restriction": "no_left_turn", "except": "bicycle;motorcycle"}), {("noLeft", ()): s.CAR})
        self.assertEqual(s.bans({"restriction": "no_u_turn", "except": "motorcar"}), {("noUTurn", ()): 5})
        self.assertEqual(s.bans({"restriction:motorcycle": "no_straight_on"}), {("noStraight", ()): s.MOTORBIKE})
        self.assertEqual(s.bans({"restriction:taxi:conditional": "no_left_turn @ (06:00-09:00)"}), {})
        self.assertEqual(s.bans({"restriction": "no_left_turn", "implicit": "yes"}), {})
        self.assertEqual(s.bans({"restriction": "no_entry"}), {})

    def test_hours(self):
        when = ((127, 360, 540), (127, 960, 1140))
        self.assertEqual(s.bans({"restriction:conditional": "no_left_turn @ (06:00-09:00,16:00-19:00)"}), {("noLeft", when): 7})
        self.assertEqual(s.bans({"restriction": "no_u_turn @ (06:00-09:00,16:00-19:00)"}), {("noUTurn", when): 7})
        self.assertEqual(s.bans({"restriction:conditional": "no_left_turn @ 06:00-09:00"}), {("noLeft", when[:1]): 7})
        self.assertEqual(s.bans({"restriction:conditional": "no_left_turn @ (weight>3.5)"}), {})
        # Always for cars, at some hours for everybody.
        self.assertEqual(s.bans({"restriction:motorcar": "no_left_turn", "restriction:conditional": "no_left_turn @ (06:00-09:00)"}),
                         {("noLeft", ()): s.CAR, ("noLeft", when[:1]): 5})


class Places(unittest.TestCase):
    def test_the_way_of_the_traffic(self):
        for line in [(WEST, J), (J, WEST)]:
            self.assertEqual(s.place({"members": [member("from", *line), member("via", J, kind="node"), member("to", J, NORTH)]}), (J, 90))
        # Over a short road in between.
        self.assertEqual(s.place({"members": [member("from", WEST, J), member("via", J, NORTH), member("to", NORTH, WEST)]}), (J, 90))

    def test_unclear(self):
        self.assertIsNone(s.place({"members": [member("from", WEST, J, EAST), member("via", J, kind="node")]}))
        self.assertIsNone(s.place({"members": [member("from", WEST, J)]}))
        self.assertIsNone(s.place({"members": [member("via", J, kind="node")]}))

    def test_one_sign_for_two_roads(self):
        one = {"tags": {"restriction": "no_left_turn", "except": "motorcycle"}, "members": [member("from", WEST, J), member("via", J, kind="node"), member("to", J, NORTH)]}
        two = {"tags": {"restriction": "no_left_turn", "except": "motorcar"}, "members": one["members"]}
        self.assertEqual(s.turns([one, two]), {"noLeft": [[10.8, 106.7, 90, 7]]})

    def test_bumps(self):
        node = {"lat": J[0], "lon": J[1], "tags": {"traffic_calming": "bump"}}
        lines = {J: [[WEST, J, EAST]]}
        self.assertEqual(s.bumps([node], lines), [[10.8, 106.7]])
        self.assertEqual(s.bumps([node | {"tags": {"direction": "forward"}}], lines), [[10.8, 106.7, 90]])
        self.assertEqual(s.bumps([node | {"tags": {"direction": "backward"}}], lines), [[10.8, 106.7, 270]])
        self.assertEqual(s.bumps([node | {"tags": {"direction": "forward"}}], {J: [[J, EAST]]}), [[10.8, 106.7, 90]])


if __name__ == "__main__":
    unittest.main()
