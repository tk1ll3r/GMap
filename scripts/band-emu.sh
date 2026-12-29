#!/bin/sh
# Set up and start a virtual Band 10, Xiaomi's own emulator, as the Docker container `band10`: scripts/band-emu.sh
# Downloads about 420 MB the first time and keeps 2.5 GB in ~/.cache/duongdi-emu.
set -e
cd "$(dirname "$0")/.."
home="${DUONGDI_EMU:-$HOME/.cache/duongdi-emu}"
site=https://vela-ide.cnbj3-fusion.mi-fds.com/vela-ide
docker image inspect duongdi-aiot > /dev/null 2>&1 || docker build -t duongdi-aiot watch/docker
docker image inspect duongdi-emu > /dev/null 2>&1 || docker build -t duongdi-emu watch/docker-emu
mkdir -p "$home/zip" "$home/sdk/emulator" "$home/sdk/system-images/vela-watch-5.0" "$home/sdk/skins" "$home/sdk/modem_simulator" "$home/vvd" "$home/home/.vela" "$home/home/.android"

# The server is far away and slow: go on where a download broke off.
get() {
  [ ! -f "$home/zip/$2.done" ] || return 0
  for _ in 1 2 3 4 5 6 7 8; do
    if curl -sSf -C - --connect-timeout 20 --speed-limit 2000 --speed-time 40 -o "$home/zip/$2" "$site/$1" && unzip -q -o "$home/zip/$2" -d "$home/sdk/$3"; then
      touch "$home/zip/$2.done"; rm "$home/zip/$2"; return 0
    fi
    sleep 3
  done
  echo "Không tải được $1"; return 1
}
get emulator/v0.1.0/linux-x86_64.zip emulator.zip emulator & a=$!
get system-images/vela-watch-5.0/20250716/vela-watch-5.0.zip image.zip system-images/vela-watch-5.0 & b=$!
get skins/v0.0.10/skins.zip skins.zip skins & c=$!
get modem_simulator/v0.0.3/modem_simulator.zip modem.zip modem_simulator & d=$!
wait $a; wait $b; wait $c; wait $d

ln -sfn /emu/vvd "$home/home/.vela/vvd"; ln -sfn /emu/sdk "$home/home/.vela/sdk"; ln -sfn /emu/vvd "$home/home/.android/avd"
cp watch/docker-emu/create.js watch/docker-emu/start.sh "$home/"
chmod +x "$home/start.sh"
[ -f "$home/vvd/band10.vvd/vela_data.bin" ] || docker run --rm -u "$(id -u):$(id -g)" -e HOME=/emu/home -v "$home":/emu duongdi-emu node /emu/create.js > /dev/null
docker rm -f band10 > /dev/null 2>&1 || true
# Docker refuses more CPUs than there are; GitHub's machines have four.
cpus="$(docker info --format '{{.NCPU}}')"; [ "$cpus" -le 6 ] || cpus=6
docker run -d --name band10 -u "$(id -u):$(id -g)" --cpus "$cpus" --memory 4g -v "$home":/emu duongdi-emu /emu/start.sh > /dev/null
n=0
until docker logs band10 2>&1 | grep -q 'Startup home app'; do n=$((n + 1)); [ $n -lt 240 ] || { echo "Band ảo không khởi động"; exit 1; }; sleep 0.5; done
echo "Band ảo đang chạy"
