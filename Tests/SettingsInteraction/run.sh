#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$ROOT/Tools/Scripts/toolchain.sh"
if [[ -z "${SDKROOT:-}" ]]; then require_toolchain; fi
OUTPUT="${1:-$ROOT/build/settings-interaction-regression}"
mkdir -p "$OUTPUT"
rm -f "$OUTPUT/results.json"
APP="$OUTPUT/Gaze Settings Fixture.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
ditto "$ROOT/Resources/zh-Hans.lproj" "$APP/Contents/Resources/zh-Hans.lproj"
python3 "$ROOT/Tests/SettingsInteraction/generate.py" "$OUTPUT/SettingsFixture.swift"
xcrun swiftc -parse-as-library -target "$(host_target)" -module-cache-path "$OUTPUT/modules" \
    "$ROOT/Sources/App/Theme.swift" \
    "$ROOT/Sources/Setup/SetupScaffold.swift" \
    "$ROOT/Sources/App/ReleaseNotesView.swift" \
    "$ROOT/Sources/Setup/SetupAccessibilityDemo.swift" \
    "$ROOT/Sources/Setup/SetupShot.swift" \
    "$ROOT/Sources/Setup/SetupControls.swift" \
    "$ROOT/ThirdParty/TourKit/TourKit.swift" \
    "$ROOT/Sources/Setup/GazeTourSizing.swift" \
    "$ROOT/Sources/Enrollment/EnrollmentRing.swift" \
    "$ROOT/Tests/Onboarding/Stubs.swift" \
    "$ROOT/Tests/SettingsInteraction/ServiceStubs.swift" \
    "$ROOT/Tests/SettingsInteraction/Tests.swift" \
    "$ROOT/Tests/SettingsInteraction/CaptureTests.swift" \
    "$OUTPUT/SettingsFixture.swift" "$OUTPUT/CaptureFixture.swift" -o "$APP/Contents/MacOS/SettingsFixture"
python3 - "$APP/Contents/Info.plist" <<'PY'
import plistlib,sys
with open(sys.argv[1], 'wb') as stream:
    plistlib.dump({'CFBundleIdentifier':'com.gazeunlock.SettingsInteractionFixture',
                  'CFBundleExecutable':'SettingsFixture', 'CFBundleName':'Gaze Settings Fixture',
                  'CFBundlePackageType':'APPL', 'LSMinimumSystemVersion':'26.0', 'CFBundleDevelopmentRegion':'en'}, stream)
PY
codesign --force --sign - "$APP" >/dev/null 2>&1
"$APP/Contents/MacOS/SettingsFixture" "$OUTPUT" -AppleLanguages '(en)' "${@:2}"
"$APP/Contents/MacOS/SettingsFixture" "$OUTPUT" -AppleLanguages '(zh-Hans)' --localized-capture
