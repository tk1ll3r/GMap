#!/bin/sh
# Show the Band app on a virtual Band: scripts/band-demo.sh script.js picture.png ["seconds seconds..."]
# With "film:SECONDS" as a step and film.webm in the place of the picture it films that long; scripts/bench/film-score.py measures the film.
# The step "shake" shakes the wrist for a second. LOG=file keeps what the page and the system have said.
# SRC=folder: a changed copy of watch/src, to compare two versions of the page.
# BAND=name: another container than `band10`, which scripts/band-emu.sh starts.
# script.js exports `script`, a list of [ms, message].
set -e
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
src="${SRC:-watch/src}" band="${BAND:-band10}"
mkdir -p "$work/src/common" "$work/src/pages/index"
[ -z "$SRC" ] || cp -r "$SRC/." "$work/src/"
cp watch/test/fake-phone.js "$work/src/common/"
cp "$1" "$work/src/common/demo-script.js"
sed "s#'@system.interconnect'#'../../common/fake-phone.js'#; s#^import brightness .*#const brightness = null#" "$src/pages/index/index.ux" > "$work/src/pages/index/index.ux"
chmod -R a+rX "$work"
scripts/watch.sh "$work" "$work/demo.rpk" > "$work/log" 2>&1 || { cat "$work/log"; exit 1; }
emu() { docker exec -e HOME=/emu/home "$band" adb -s emulator-5554 "$@"; }
# A fresh start each time: the virtual Band falls over when an app is reopened quickly.
docker restart -t 1 "$band" > /dev/null
since() { docker logs --since "$(docker inspect -f '{{.State.StartedAt}}' "$band")" "$band" 2>&1; }
await() {
  n=0
  until since | grep -q "$1"; do n=$((n + 1)); [ $n -lt 160 ] || { echo "Band ảo không tới bước: $1"; exit 1; }; sleep 0.5; done
}
await 'Startup home app'
docker cp -q "$work/demo.rpk" "$band:/tmp/demo.rpk"
emu push /tmp/demo.rpk /data/quickapp/demo.rpk > /dev/null
# Pictures of the last demo have the same names; the page would tidy them away while this one writes them.
emu shell rm -r /data/cache/vn.duongdi.app/map > /dev/null 2>&1 || true
emu shell pm install /data/quickapp/demo.rpk | grep -v '^$' | tail -1
sleep 0.5
emu shell am start vn.duongdi.app > /dev/null
await 'to phone: {"t":"HELLO"'
# A picture after each of the given waits: out.png, out-2.png... "tap:X,Y" touches the glass instead,
# "down:X,Y" puts a finger on it or moves it there, and "up:X,Y" takes it off.
i=1
for step in ${3:-1}; do
  case "$step" in
    tap:*|down:*|up:*)
      at="${step#*:}"
      [ "${step%%:*}" = up ] || emu emu event mouse "${at%,*}" "${at#*,}" 0 1 > /dev/null
      [ "${step%%:*}" = down ] || { sleep 0.1; emu emu event mouse "${at%,*}" "${at#*,}" 0 0 > /dev/null; }
      continue ;;
    shake)
      docker exec -e HOME=/emu/home "$band" sh -c 'a="adb -s emulator-5554 emu sensor set acceleration"
        for _ in 1 2 3 4 5 6; do $a 24:9.8:0; sleep 0.08; $a 0:9.8:0; sleep 0.08; done' > /dev/null
      continue ;;
    film:*)
      emu emu screenrecord start --fps 60 --bit-rate 20000000 --time-limit "${step#film:}" /tmp/film.webm > /dev/null
      sleep "$((${step#film:} + 1))"
      emu emu screenrecord stop > /dev/null
      sleep 1
      docker cp -q "$band:/tmp/film.webm" "$2"
      since > "${2%.webm}.log"
      continue ;;
  esac
  sleep "$step"
  emu emu screenrecord screenshot "/tmp/shot$i.png" > /dev/null
  if [ $i = 1 ]; then docker cp -q "$band:/tmp/shot$i.png" "$2"; else docker cp -q "$band:/tmp/shot$i.png" "${2%.png}-$i.png"; fi
  i=$((i + 1))
done
[ -z "$LOG" ] || since > "$LOG"
since | grep -E 'AIOTJS.*ERROR|TypeError|panic' | grep -vE 'ide path|channel manager' | cut -c1-200 | sort -u | head -10 || true
