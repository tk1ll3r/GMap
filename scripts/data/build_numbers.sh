#!/bin/sh
# Makes the file with the house numbers and alleys of TP.HCM: scripts/data/build_numbers.sh [work folder] [--test]
# Needs python3, 1 GB of disk, 4 GB of memory and about 3 minutes besides the download of 340 MB. Result: App/Resources/numbers.bin
#
# What is in it, where it comes from and what --test does: see scripts/data/build_numbers.py.
set -e
cd "$(dirname "$0")/../.."
case "$1" in ""|--*) WORK=build/numbers;; *) WORK=$1; shift;; esac
mkdir -p "$WORK"
[ -x "$WORK/python/bin/python" ] || python3 -m venv "$WORK/python"
"$WORK/python/bin/python" -c 'import duckdb, osmium' 2>/dev/null || "$WORK/python/bin/pip" install --quiet --disable-pip-version-check duckdb==2.0.1 osmium==4.4.0
[ -f "$WORK/vietnam.osm.pbf" ] || curl -fL --retry 3 -o "$WORK/vietnam.osm.pbf" https://download.geofabrik.de/asia/vietnam/vietnam-latest.osm.pbf
exec "$WORK/python/bin/python" -B scripts/data/build_numbers.py "$WORK" App/Resources/numbers.bin "$@"
