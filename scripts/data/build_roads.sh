#!/bin/sh
# Makes the files with which the app finds routes without a network: scripts/data/build_roads.sh [work folder]
# Needs Docker, about 6 GB of disk and 6 minutes. Results: out/roads/GNavi-<region>-<day>.tar
#
# The version of Valhalla has to match the one inside the app (valhalla-mobile in project.yml).
set -e
cd "$(dirname "$0")/../.."
WORK=${1:-build/roads}; OUT=out/roads
mkdir -p "$WORK" "$OUT"
WORK=$(cd "$WORK" && pwd); OUT=$(cd "$OUT" && pwd)
[ -f "$WORK/vietnam.osm.pbf" ] || curl -fL --retry 3 -o "$WORK/vietnam.osm.pbf" https://download.geofabrik.de/asia/vietnam/vietnam-latest.osm.pbf
# Speeds people really drive, by country and kind of road; without them all times come out half as long.
[ -f "$WORK/default_speeds.json" ] || curl -fL -o "$WORK/default_speeds.json" https://raw.githubusercontent.com/OpenStreetMapSpeeds/schema/master/default_speeds.json
exec docker run --rm --cpus 8 --memory 9g -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$WORK":/work -v "$OUT":/out -v "$PWD/scripts":/scripts:ro \
    --entrypoint python3 ghcr.io/valhalla/valhalla:3.9.2 -B /scripts/data/build_roads.py
