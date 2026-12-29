#!/bin/sh
# Tests of the Core package on Linux: scripts/test.sh [--filter X]
# Without a filter it builds once and then runs the classes in two groups side by side.
set -e
python3 -B "$(dirname "$0")/data/test_places.py"
python3 -B "$(dirname "$0")/data/test_signs.py"
cd "$(dirname "$0")/../Core"
# The build cache only works when the folder is always mounted at the same place.
run() { docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/w -w /w swift:6.2 "$@"; }
[ $# -eq 0 ] || { run swift test "$@"; exit; }
run swift build --build-tests
tests=.build/debug/CorePackageTests.xctest
classes="$(run $tests --list-tests | sed -n 's|^ *\([A-Za-z]*\.[A-Za-z]*\)/.*|\1|p' | sort -u)"
[ -n "$classes" ] || { echo "error: no tests found"; exit 1; }
# Drawing maps takes as long as everything else together.
slow="$(echo "$classes" | grep '\.MapTests$')"
quick="$(echo "$classes" | grep -v '\.MapTests$' | paste -sd,)"
logs="$(mktemp -d)"
(if run $tests "$slow" > "$logs/slow" 2>&1; then touch "$logs/slow.passed"; fi) &
(if run $tests "$quick" > "$logs/quick" 2>&1; then touch "$logs/quick.passed"; fi) &
wait
code=0
for group in quick slow; do
  cat "$logs/$group"
  [ -f "$logs/$group.passed" ] || { echo "error: the $group group did not pass"; code=1; }
done
rm -r "$logs"
exit $code
