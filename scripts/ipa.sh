#!/bin/sh
# Fetches the newest build from GitHub: scripts/ipa.sh [branch, else main]
# out/GNavi.ipa is the whole app, with the house numbers and the rider's own signs if this machine has them: they are not in git.
# So that file is for your own phone only. Never upload it; releases take the build of GitHub.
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
# What this machine has and GitHub must not have goes into the app here. Another worktree finds it in the main one.
main="$(git rev-parse --path-format=absolute --git-common-dir)/.."
put="$new/x/Payload/DuongDi.app"
mkdir -p "$put"
add() { # name in the app, what it is, places to look
  name=$1 what=$2; shift 2
  for from in "$@"; do
    [ -f "$from" ] || continue
    cp "$from" "$put/$name"
    (cd "$new/x" && zip -q ../DuongDi.ipa "Payload/DuongDi.app/$name")
    echo "Đã ghép $what: $from"
    return
  done
  echo "CHÚ Ý: không có $what ($name), app cài ra sẽ thiếu phần này"
}
add numbers.bin "số nhà TP.HCM" App/Resources/numbers.bin "$main/App/Resources/numbers.bin"
add own-signs.json "biển báo riêng" App/Resources/own-signs.json "$main/App/Resources/own-signs.json" "$main/../bien-rieng/bien-bao-mapillary.json"
rm -r "$new/x"
cp "$new/DuongDi.ipa" "$new/GNavi-gon.ipa"
zip -qd "$new/GNavi-gon.ipa" 'Payload/DuongDi.app/PlugIns/*'
mkdir -p out
mv "$new/DuongDi.ipa" out/GNavi.ipa
mv "$new/GNavi-gon.ipa" out/
rmdir "$new"
ls -l out/*.ipa
