#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
source "$ROOT/Tools/Scripts/MainAppSources.sh"
collect_gaze_main_sources "$ROOT"
for required in AutoFillPromptApproval.swift AutofillSettings.swift AutofillSecurity.swift; do
	found=false
	for source in "${GAZE_MAIN_SOURCES[@]}"; do
		if [ "$(basename "$source")" = "$required" ]; then found=true; break; fi
	done
	if [ "$found" != true ]; then echo "FAIL: password autofill source $required is excluded from Gaze" >&2; exit 1; fi
done
echo "PASS password autofill sources are included in Gaze"
if [ -e "$ROOT/Sources/Security/FaceCheck.swift" ]; then
	echo "FAIL: retired weak FaceCheck source exists" >&2; exit 1
fi
echo "PASS retired weak FaceCheck is not part of Gaze"
grep -q 'syncAutoFillPromptApproval' "$ROOT/Sources/App/GazeApp.swift"
grep -q 'PasswordAutofillSection' "$ROOT/Sources/App/SettingsView.swift"
grep -q 'approveAutoFillPrompts' "$ROOT/Sources/App/AutofillSettings.swift"
grep -q 'approveAutoFillPrompts' "$ROOT/Sources/App/Preferences.swift"
echo "PASS Apple AutoFill prompt approval is wired to runtime, settings and preferences"
for required in LockWatcher.swift PasswordVault.swift BiometricGate.swift LockScreenPasswordSubmission.swift; do
	found=false
	for source in "${GAZE_MAIN_SOURCES[@]}"; do
		if [ "$(basename "$source")" = "$required" ]; then found=true; break; fi
	done
	if [ "$found" != true ]; then echo "FAIL: missing Mac-unlock protection $required" >&2; exit 1; fi
done
echo "PASS Mac-unlock and owner-authentication protections remain included"
grep -qE -- '--options runtime' "$ROOT/build.sh"
echo "PASS the build enables Hardened Runtime"
echo "5 product-boundary checks passed; no credential access or app launch"
