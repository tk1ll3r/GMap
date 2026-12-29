#!/usr/bin/env python3
"""Sums up what LinkBench has written: latency-report.py link.csv [another.csv …]

One line for each way of sending, link and load, averaged over how busy the Band is and how many frames get lost.
"""
import csv
import statistics
import sys


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    groups = {}
    for name in sys.argv[1:]:
        with open(name, newline="") as stream:
            for row in csv.DictReader(stream):
                groups.setdefault((row["name"], int(row["bytes/s"]), float(row["picture every"])), []).append(row)
    print("Seconds. age: since the GPS fix the words on the glass belong to. arrow: from a new arrow on the phone to the same on the glass.")
    columns = ["age p50", "age p95", "age p99", "arrow p50", "arrow p95", "pictures/min", "repeats/min"]
    print(f"{'':20}{'B/s':>6} {'every':>5} " + " ".join(f"{c:>12}" for c in columns) + f"{'arrow max':>12}")
    for (name, rate, every), rows in groups.items():
        means = " ".join(f"{statistics.mean(float(r[c]) for r in rows):12.2f}" for c in columns)
        print(f"{name:20}{rate:6} {every:5.1f} {means}{max(float(r['arrow max']) for r in rows):12.2f}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
