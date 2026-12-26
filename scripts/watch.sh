#!/bin/sh
# Test and pack the Band app: scripts/watch.sh [folder with replacement sources] [output.rpk]
# The packer runs in Docker. The result goes into the iPhone app, which installs it on the Band.
set -e
cd "$(dirname "$0")/.."
extra="$1"
out="${2:-App/Resources/DuongDi.rpk}"
docker image inspect duongdi-aiot >/dev/null 2>&1 || docker build -t duongdi-aiot watch/docker
run() { docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp "$@"; }

# The Band only accepts an update signed with the same certificate: keep a copy of watch/sign somewhere safe.
if [ ! -f watch/sign/release/private.pem ]; then
  mkdir -p watch/sign/release watch/sign/debug
  run -v "$PWD/watch/sign":/sign duongdi-aiot openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -sha256 \
    -subj "/CN=vn.duongdi.app" -keyout /sign/release/private.pem -out /sign/release/certificate.pem 2>/dev/null
  cp watch/sign/release/*.pem watch/sign/debug/
  chmod 600 watch/sign/*/private.pem
  echo "Đã tạo chứng chỉ mới trong watch/sign. Hãy sao lưu thư mục này."
fi

version="$(sed -n 's/.*"versionCode": *\([0-9]*\).*/\1/p' watch/src/manifest.json)"
grep -q "watchVersion = $version\$" App/Model/BandManager.swift || { echo "watchVersion trong BandManager.swift phải là $version"; exit 1; }

tests="$(run -v "$PWD/watch":/w:ro -w /w duongdi-aiot sh -c 'node --test test/*.test.mjs')" || { echo "$tests" | grep -vE '^ *(---|\.\.\.|duration_ms|type)' | head -60; exit 1; }
mkdir -p watch/dist
[ -z "$extra" ] || extra="-v $extra:/extra:ro"
# shellcheck disable=SC2086
# As root: the packer insists on changing the mode of its own files.
docker run --rm -e OWNER="$(id -u):$(id -g)" -v "$PWD/watch":/w:ro -v "$PWD/watch/dist":/out $extra duongdi-aiot sh -c '
  mkdir /tmp/app && cd /tmp/app && cp -r /w/src /w/sign /w/package.json . && if [ -d /extra ]; then cp -r /extra/. .; fi
  aiot release --drop-console false > /tmp/log 2>&1 || { cat /tmp/log; exit 1; }
  grep -iE "error|warn" /tmp/log || true
  cp dist/*.rpk /out/app.rpk || { cat /tmp/log; exit 1; }
  chown "$OWNER" /out/app.rpk'
mkdir -p "$(dirname "$out")"
cp watch/dist/app.rpk "$out"
ls -l "$out"
