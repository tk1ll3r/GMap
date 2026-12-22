"""Second half of build_roads.sh; runs inside Valhalla's Docker image."""
import json
import os
import re
import shutil
import sqlite3
import subprocess
import tarfile

WORK, OUT = "/work", "/out"
PBF = WORK + "/vietnam.osm.pbf"
# Name in the app, file name, southern and northern limit. They overlap, so that rides across a limit work with either file.
REGIONS = [("Cả nước", "ca-nuoc", 8.0, 24.0), ("Miền Nam", "mien-nam", 8.0, 12.75), ("Miền Trung", "mien-trung", 11.5, 18.5), ("Miền Bắc", "mien-bac", 17.75, 24.0)]
SIDE = {0: 4.0, 1: 1.0, 2: 0.25}


def run(*command, log):
    print(command[0], flush=True)
    with open(f"{WORK}/{log}", "w") as out:
        subprocess.run(command, check=True, stdout=out, stderr=subprocess.STDOUT)


def config(tiles, extract):
    text = subprocess.run(["valhalla_build_config", "--mjolnir-tile-dir", tiles, "--mjolnir-tile-extract", extract,
                           "--mjolnir-admin", WORK + "/admin.sqlite", "--mjolnir-concurrency", "8"], check=True, capture_output=True).stdout
    c = json.loads(text)
    m = c["mjolnir"]
    for key in ("timezone", "traffic_extract", "landmarks"):
        m.pop(key, None)
    # Ways that no engine may use only make the file larger.
    for key in ("include_bicycle", "include_pedestrian", "include_construction", "include_platforms", "import_bike_share_stations"):
        m[key] = False
    m["default_speeds_config"] = WORK + "/default_speeds.json"
    path = tiles.rstrip("/") + ".json"
    with open(path, "w") as out:
        json.dump(c, out)
    return path


def add_country():
    """A map cut out at the border lacks the border itself, and roads outside any country get the world's average speeds
    instead of those of Vietnam. The country is the sum of its provinces."""
    with sqlite3.connect(WORK + "/admin.sqlite") as db:
        db.enable_load_extension(True)
        db.load_extension("mod_spatialite")
        levels = {level for level, in db.execute("SELECT DISTINCT admin_level FROM admins")}
        if 2 in levels or 4 not in levels:
            return
        row = db.execute("INSERT INTO admins (admin_level, iso_code, name, name_en, drive_on_right, allow_intersection_names, geom) "
                         "SELECT 2, 'VN', 'Việt Nam', 'Vietnam', 1, 0, CastToMulti(ST_Union(geom)) FROM admins WHERE admin_level = 4").lastrowid
        print(db.execute("UPDATE admins SET parent_admin = ? WHERE admin_level = 4", (row,)).rowcount, "provinces", flush=True)


def corner(path):
    """South-west corner and side of a tile, from its file name."""
    level = int(path.split("/")[0])
    number, side = int(re.sub(r"\D", "", path.split("/", 1)[1])), SIDE[level]
    columns = int(360 / side)
    return number // columns * side - 90, number % columns * side - 180, side


def main():
    tiles = WORK + "/tiles"
    whole = config(tiles, WORK + "/all.tar")
    # Building takes minutes: keep what is there unless the map is newer.
    if not os.path.isdir(tiles + "/2") or os.path.getmtime(tiles + "/2") < os.path.getmtime(PBF):
        shutil.rmtree(tiles, ignore_errors=True)
        run("valhalla_build_admins", "-c", whole, PBF, log="admins.log")
        add_country()
        run("valhalla_build_tiles", "-c", whole, PBF, log="tiles.log")
    info = subprocess.run(["date", "-u", "-d", "@%d" % os.path.getmtime(PBF), "+%Y-%m-%d"], capture_output=True, text=True).stdout.strip()
    every = [os.path.relpath(os.path.join(folder, name), tiles) for folder, _, names in os.walk(tiles) for name in names if name.endswith(".gph")]
    for title, short, south, north in REGIONS:
        part = f"{WORK}/part-{short}"
        shutil.rmtree(part, ignore_errors=True)
        box = [180.0, 90.0, -180.0, -90.0]
        for path in every:
            lat, lon, side = corner(path)
            if lat >= north or lat + side <= south:
                continue
            os.makedirs(os.path.dirname(f"{part}/{path}"), exist_ok=True)
            os.link(f"{tiles}/{path}", f"{part}/{path}")
            if side == SIDE[2]:
                box = [min(box[0], lon), min(box[1], lat), max(box[2], lon + side), max(box[3], lat + side)]
        if box[0] > box[2]:  # A smaller map than Vietnam: nothing here.
            shutil.rmtree(part, ignore_errors=True)
            continue
        file = f"{OUT}/DuongDi-{short}-{info.replace('-', '')}.tar"
        run("valhalla_build_extract", "-c", config(part, file), "--overwrite", log=f"extract-{short}.log")
        # The app reads this to tell the user what the file is. It has to come last: Valhalla wants its index first.
        about = f"{part}/about.json"
        with open(about, "w") as out:
            json.dump({"name": title, "date": info, "box": box}, out, ensure_ascii=False)
        with tarfile.open(file, "a:", format=tarfile.USTAR_FORMAT) as tar:
            tar.add(about, arcname="about.json")
        shutil.rmtree(part)
        print(f"{file.replace(OUT, 'out/roads')}: {os.path.getsize(file) / 1e6:.0f} MB, {box}", flush=True)


main()
