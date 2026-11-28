#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$ROOT/Tools/Release/Signing.sh"
BUILD="$(mktemp -d "${TMPDIR:-/tmp}/gaze-signing-upgrade.XXXXXX")"
trap 'rm -rf "$BUILD"' EXIT

signature() {
	codesign --force --sign - --identifier "$1" --requirements "=designated => identifier \"$1\"" "$2"
}

cp /usr/bin/true "$BUILD/installed"
cp /usr/bin/true "$BUILD/candidate"
signature com.gazeunlock.Tests.SigningUpgrade "$BUILD/installed"
cp "$BUILD/installed" "$BUILD/unchanged"
gaze_verify_upgrade_identity "$BUILD/installed" "$BUILD/unchanged"

signature com.gazeunlock.Tests.DifferentApp "$BUILD/candidate"
if gaze_verify_upgrade_identity "$BUILD/installed" "$BUILD/candidate" 2>"$BUILD/rejection"; then
	echo 'FAIL: a different signing requirement was accepted' >&2
	exit 1
fi
rg -q 'Signing requirement changed' "$BUILD/rejection"
codesign --force --sign - --options runtime --identifier com.gazeunlock.Tests.SigningUpgrade \
	--requirements '=designated => identifier "com.gazeunlock.Tests.SigningUpgrade"' "$BUILD/candidate"
codesign --verify --strict -R '=identifier "com.gazeunlock.Tests.SigningUpgrade"' "$BUILD/candidate"
if gaze_verify_upgrade_identity "$BUILD/installed" "$BUILD/candidate" 2>"$BUILD/rejection"; then
	echo 'FAIL: a different code hash without an Apple signing identity was accepted' >&2
	exit 1
fi
rg -q 'cannot reuse Gaze' "$BUILD/rejection"
printf 'PASS: unchanged code accepted; signing requirement and non-Apple code hash changes rejected.\n'
