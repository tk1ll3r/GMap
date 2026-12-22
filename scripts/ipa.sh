#!/bin/sh
# Fetches the newest build from GitHub: scripts/ipa.sh
# out/GNavi.ipa is the whole app. out/GNavi-gon.ipa lacks the lock screen card and the share button,
# for the case that the installer stumbles over app extensions.
set -e
cd "$(dirname "$0")/.."
run=$(gh run list --workflow ios.yml --status success --limit 1 --json databaseId --jq '.[0].databaseId')
new=$(mktemp -d)
# The download sometimes stands still for good: start it again.
for try in 1 2 3 4; do
  timeout 60 gh run download "$run" --name DuongDi-unsigned --dir "$new" && break
  [ $try -lt 4 ] || { echo "Không tải được gói từ GitHub"; exit 1; }
done
cp "$new/DuongDi.ipa" "$new/GNavi-gon.ipa"
zip -qd "$new/GNavi-gon.ipa" 'Payload/DuongDi.app/PlugIns/*'
mkdir -p out
mv "$new/DuongDi.ipa" out/GNavi.ipa
mv "$new/GNavi-gon.ipa" out/
rmdir "$new"
ls -l out/*.ipa
