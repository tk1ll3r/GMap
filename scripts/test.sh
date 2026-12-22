#!/bin/sh
# Core tests on Linux: scripts/test.sh [swift test options]
cd "$(dirname "$0")/../Core" || exit 1
# The build cache only works when the folder is always mounted at the same place.
exec docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD":/w -w /w swift:6.2 swift test "$@"
