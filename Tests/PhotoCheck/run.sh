#!/bin/bash
# The photo check by movement (BackgroundMotionCheck) on synthetic frames: a real turn, a
# tilted or nodded picture, a plain wall, a face that didn't move, and a change of exposure.
# No camera, no face data, no credentials.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUILD="$(mktemp -d "${TMPDIR:-/tmp}/gaze-photo-check.XXXXXX")"
trap 'rm -rf "$BUILD"' EXIT
xcrun swiftc -O -module-cache-path "${CLANG_MODULE_CACHE_PATH:-$BUILD/modules}" \
	"$ROOT/Sources/Recognition/BackgroundMotionCheck.swift" \
	"$ROOT/Tests/PhotoCheck/main.swift" \
	-o "$BUILD/photo-check"
"$BUILD/photo-check"
