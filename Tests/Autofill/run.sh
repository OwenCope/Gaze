#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
source "$ROOT/Tools/Scripts/toolchain.sh"
require_toolchain
SDK="$(oldest_usable_sdk | awk '{print $1}')"
BUILD="$(mktemp -d "${TMPDIR:-/tmp}/gaze-autofill-tests.XXXXXX")"
trap 'rm -rf "$BUILD"' EXIT
xcrun swiftc -parse-as-library -warnings-as-errors -sdk "$SDK" -target "$(host_target)" \
	"$ROOT/Sources/App/Localization.swift" \
	"$ROOT/Sources/Browser/BrowserProtocol.swift" \
	"$ROOT"/Sources/Autofill/OneTimeCode.swift \
	"$ROOT"/Sources/Autofill/AutofillSite.swift \
	"$ROOT"/Sources/Autofill/AutofillLogin.swift \
	"$ROOT"/Sources/Autofill/PasswordImport.swift \
	"$ROOT"/Sources/Autofill/AutofillVault.swift \
	"$ROOT"/Sources/Autofill/AutofillProtocol.swift \
	"$ROOT"/Sources/Autofill/AutofillIcons.swift \
	"$ROOT/Tests/Autofill/Tests.swift" \
	-framework AppKit \
	-o "$BUILD/autofill-tests"
"$BUILD/autofill-tests" -appLanguage english
