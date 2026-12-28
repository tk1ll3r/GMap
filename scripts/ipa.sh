#!/bin/sh
# Fetches the newest build from GitHub: scripts/ipa.sh [branch, else main]
# out/GNavi.ipa is the whole app, with the house numbers if this machine has App/Resources/numbers.bin: they are not in git.
# out/GNavi-gon.ipa lacks the lock screen card and the share button,
# for the case that the installer stumbles over app extensions.
set -e
cd "$(dirname "$0")/.."
branch="${1:-main}"
run=$(gh run list --workflow ios.yml --branch "$branch" --status success --limit 1 --json databaseId --jq '.[0].databaseId')
[ -n "$run" ] || { echo "Chưa có bản build nào thành công trên nhánh $branch"; exit 1; }
new=$(mktemp -d)
package=$(gh api "repos/{owner}/{repo}/actions/runs/$run/artifacts" --jq '.artifacts[] | select(.name == "DuongDi-unsigned") | .archive_download_url')
[ -n "$package" ] || { echo "GitHub không còn giữ gói của bản build $run"; exit 1; }
# The download sometimes stands still for good: go on from there with a new link. The token goes only to GitHub, and not by way of the command line.
for try in 1 2 3 4 5 6; do
  link=$(printf 'header = "Authorization: Bearer %s"\n' "$(gh auth token)" | curl -sS -K - -o /dev/null -w '%{redirect_url}' "$package") &&
    curl -fsS -C - --speed-limit 2000 --speed-time 15 -o "$new/package.zip" "$link" && break
  [ $try -lt 6 ] || { echo "Không tải được gói từ GitHub"; exit 1; }
done
unzip -q "$new/package.zip" -d "$new"
rm "$new/package.zip"
# Another worktree finds the numbers in the main one.
numbers=App/Resources/numbers.bin
[ -f "$numbers" ] || numbers="$(git rev-parse --path-format=absolute --git-common-dir)/../$numbers"
if [ -f "$numbers" ]; then
  mkdir -p "$new/x/Payload/DuongDi.app"
  cp "$numbers" "$new/x/Payload/DuongDi.app/"
  (cd "$new/x" && zip -q ../DuongDi.ipa Payload/DuongDi.app/numbers.bin)
  rm "$new/x/Payload/DuongDi.app/numbers.bin"
  rmdir "$new/x/Payload/DuongDi.app" "$new/x/Payload" "$new/x"
fi
cp "$new/DuongDi.ipa" "$new/GNavi-gon.ipa"
zip -qd "$new/GNavi-gon.ipa" 'Payload/DuongDi.app/PlugIns/*'
mkdir -p out
mv "$new/DuongDi.ipa" out/GNavi.ipa
mv "$new/GNavi-gon.ipa" out/
rmdir "$new"
ls -l out/*.ipa
