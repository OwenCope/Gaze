#!/bin/bash
# Builds Gaze Device Preview into build/tools and opens it. The tool writes two keys into
# Gaze's preferences (previewMacModel, previewScreen); Gaze's pictures follow at once.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="$ROOT/build/tools/Gaze Device Preview.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Art"
cp "$ROOT"/Resources/Art/lid-*.png "$ROOT"/Resources/Art/device-macbook-top*.png "$APP/Contents/Resources/Art/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.gazeunlock.devicepreview</string>
<key>CFBundleName</key><string>Gaze Device Preview</string>
<key>CFBundleExecutable</key><string>GazeDevicePreview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
xcrun swiftc -parse-as-library -O -target arm64-apple-macos26.0 "$ROOT/Tools/DevicePreview/DevicePreview.swift" -o "$APP/Contents/MacOS/GazeDevicePreview"
codesign --force --sign - "$APP" >/dev/null
echo "$APP"
[ "${1:-}" = "--no-open" ] || open "$APP"
