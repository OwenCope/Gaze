#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUILD="$(mktemp -d "${TMPDIR:-/tmp}/gaze-lockscreen-tests.XXXXXX")"
cleanup() {
	if [[ -e "$BUILD/fixture.keychain" ]]; then
		security delete-keychain "$BUILD/fixture.keychain"
	fi
	rm -rf "$BUILD"
}
trap cleanup EXIT

xcrun swiftc -parse-as-library -warnings-as-errors -Wwarning DeprecatedDeclaration \
	-module-cache-path "${CLANG_MODULE_CACHE_PATH:-$BUILD/modules}" \
	"$ROOT/Sources/Security/Keystrokes.swift" \
	"$ROOT/Sources/Security/AutofillSecurity.swift" \
	"$ROOT/Sources/Security/UnlockExecutionPolicy.swift" \
	"$ROOT/Sources/Security/LockScreenPasswordSubmission.swift" \
	"$ROOT/Sources/Security/PasswordVault.swift" \
	"$ROOT/Sources/Security/SecureVault.swift" \
	"$ROOT/Sources/Security/Keychain.swift" \
	"$ROOT/Tests/LockScreenSecurity/SubmissionTests.swift" \
	-o "$BUILD/lockscreen-tests"
if [[ "${1:-}" == --legacy-keychain ]]; then
	timeout 5s "$BUILD/lockscreen-tests" --legacy-keychain "$BUILD/fixture.keychain"
else
	"$BUILD/lockscreen-tests" "$@"
fi
