#!/usr/bin/env python3
"""Turn LatencyBench JSON into a flat CSV and print the best P95 per condition."""
import csv
import json
import pathlib
import statistics
import sys


def main() -> int:
    if len(sys.argv) not in (2, 3):
        print(f"usage: {sys.argv[0]} results.json [results.csv]", file=sys.stderr)
        return 2
    source = pathlib.Path(sys.argv[1])
    report = json.loads(source.read_text())
    rows = report.get("results", [])
    target = pathlib.Path(sys.argv[2]) if len(sys.argv) == 3 else source.with_suffix(".csv")
    fields = [
        "variant", "rttMilliseconds", "updateHz", "mapIntervalMilliseconds",
        "p50Milliseconds", "p95Milliseconds", "samples", "stalePositions", "deliveredMaps",
    ]
    with target.open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields)
        writer.writeheader()
        writer.writerows({field: row.get(field) for field in fields} for row in rows)

    groups = {}
    for row in rows:
        key = (row["updateHz"], row["rttMilliseconds"], row["mapIntervalMilliseconds"])
        groups.setdefault(key, {}).setdefault(row["variant"], []).append(row)
    print("updateHz,rttMs,mapMs,bestVariant,bestP95MedianMs,bestP50MedianMs")
    for key, variants in sorted(groups.items()):
        summary = []
        for variant, values in variants.items():
            summary.append((
                variant,
                statistics.median(row["p95Milliseconds"] for row in values),
                statistics.median(row["p50Milliseconds"] for row in values),
                statistics.median(row["stalePositions"] for row in values),
            ))
        best = min(summary, key=lambda row: (row[1], row[2], row[3]))
        print(*key, best[0], best[1], best[2], sep=",")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
