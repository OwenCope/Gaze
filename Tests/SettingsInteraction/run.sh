#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$ROOT/Tools/Scripts/toolchain.sh"
require_toolchain
OUTPUT="${1:-$ROOT/build/settings-interaction-regression}"
mkdir -p "$OUTPUT"
rm -f "$OUTPUT/results.json"
APP="$OUTPUT/Gaze Settings Fixture.app"
mkdir -p "$APP/Contents/MacOS"
python3 "$ROOT/Tests/SettingsInteraction/generate.py" "$OUTPUT/SettingsFixture.swift"
xcrun swiftc -parse-as-library -target "$(host_target)" \
	"$ROOT/Sources/App/Localization.swift" \
    "$ROOT/Sources/App/GlassMenu.swift" \
    "$ROOT/Sources/App/AppLockRing.swift" \
    "$ROOT/Sources/App/Theme.swift" "$ROOT/Sources/App/WindowChrome.swift" "$ROOT/Sources/App/SettingsRows.swift" "$ROOT/Sources/App/GazeButton.swift" "$ROOT/Sources/App/GazeGlassPanel.swift" \
    "$ROOT/Sources/Setup/SetupScaffold.swift" \
    "$ROOT/Sources/App/ReleaseNotesView.swift" \
    "$ROOT/Sources/Setup/SetupAccessibilityDemo.swift" \
    "$ROOT/Sources/Setup/SetupShot.swift" \
    "$ROOT/Sources/Setup/SetupControls.swift" \
    "$ROOT/ThirdParty/TourKit/TourKit.swift" \
    "$ROOT/Sources/Setup/GazeTourSizing.swift" \
    "$ROOT/Sources/Setup/GazeTourCard.swift" \
    "$ROOT/Sources/Setup/GazeIntro.swift" \
    "$ROOT/Sources/Setup/SetupBackdrop.swift" \
    "$ROOT/Sources/App/DesktopWallpaper.swift" \
    "$ROOT/Sources/App/UpdatesCard.swift" \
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
                  'CFBundlePackageType':'APPL', 'LSMinimumSystemVersion':'26.0'}, stream)
PY
codesign --force --sign - "$APP" >/dev/null 2>&1
"$APP/Contents/MacOS/SettingsFixture" "$OUTPUT" "${@:2}" -appLanguage english
