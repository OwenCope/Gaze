#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
source "$ROOT/Tools/Scripts/MainAppSources.sh"
collect_gaze_main_sources "$ROOT"
for source in "${GAZE_MAIN_SOURCES[@]}"; do
	case "$source" in
		*/Sources/AutofillHost/*|*/Sources/FinderExtension/*|*/AutofillSettings.swift|*/FaceCheck.swift)
			echo "FAIL: $(basename "$source") belongs to a separate program or a retired one" >&2; exit 1 ;;
	esac
done
echo "PASS Gaze's own program leaves out the browser helper, the Finder extension and retired autofill"
if grep -qE 'AutofillService|AutofillWatcher|SavedAppStore|GlobalHotKey|AutofillSection|startAutofill|autofillOnActivation' "${GAZE_MAIN_SOURCES[@]}"; then
	echo "FAIL: the retired app autofill (hotkey, saved apps) is back" >&2; exit 1
fi
echo "PASS the retired app autofill stays gone"
# Autofill's passwords are sealed by SecureVault and nothing else: no plain files, no defaults.
if grep -nE 'write\(to:|FileManager\.default\.createFile|UserDefaults' "$ROOT/Sources/Autofill/AutofillVault.swift"; then
	echo "FAIL: the Autofill vault writes somewhere other than SecureVault" >&2; exit 1
fi
grep -q 'SecureVault.store' "$ROOT/Sources/Autofill/AutofillVault.swift"
echo "PASS the Autofill vault stores only through SecureVault"
# A password or a code leaves Gaze only after the full face check.
grep -q 'approvals.faceCheck' "$ROOT/Sources/Autofill/AutofillBridge.swift"
echo "PASS Autofill releases a password only after the face check"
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
# Apple's password prompts get the Mac password only through the field's own value, never as
# typed keys another app could catch, and never into a sheet that also asks for a name.
PROMPTS="$ROOT/Sources/Security/AutoFillPromptApproval.swift"
if grep -nE 'CGEvent|\.post\(tap|Keystrokes\.' "$PROMPTS"; then
	echo "FAIL: Apple password prompts are filled with posted key events" >&2; exit 1
fi
grep -q 'plainFieldCount == 0' "$PROMPTS"
grep -q 'syncAutoFillPromptApproval' "$ROOT/Sources/App/AppServices.swift"
grep -q 'approveAutoFillPrompts' "$ROOT/Sources/App/AutofillPage.swift"
grep -q 'autoFillPromptApprovalIsStored' "$ROOT/Sources/App/Preferences.swift"
echo "PASS Apple password prompts are filled by value only, refuse name-and-password sheets, and are wired up"
echo "7 product-boundary checks passed; no credential access or app launch"
