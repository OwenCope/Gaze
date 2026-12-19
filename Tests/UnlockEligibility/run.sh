#!/bin/bash
# UnlockEligibility: the rule both of LockWatcher's checks share, checked over every combination.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUILD="$(mktemp -d -t gaze-eligibility)"; trap 'rm -rf "$BUILD"' EXIT
xcrun swiftc -parse-as-library -O "$ROOT/Sources/Security/UnlockEligibility.swift" "$ROOT/Tests/UnlockEligibility/Tests.swift" -o "$BUILD/checks"
"$BUILD/checks"
