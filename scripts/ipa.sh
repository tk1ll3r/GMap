#!/bin/sh
# Fetches the newest build from GitHub into out/DuongDi.ipa: scripts/ipa.sh
set -e
cd "$(dirname "$0")/.."
run=$(gh run list --workflow ios.yml --status success --limit 1 --json databaseId --jq '.[0].databaseId')
new=$(mktemp -d)
gh run download "$run" --name DuongDi-unsigned --dir "$new"
mkdir -p out
mv "$new/DuongDi.ipa" out/DuongDi.ipa
rmdir "$new"
ls -l out/DuongDi.ipa
