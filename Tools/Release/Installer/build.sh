#!/bin/bash
# Builds "Install Gaze.app", the window inside Gaze's DMG, signed with the same identity as the
# Gaze.app it installs.
#
#   Tools/Release/Installer/build.sh <Gaze.app> <output folder>
set -euo pipefail
GAZE="$(cd "$1" && pwd)"
OUT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$OUT/Install Gaze.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$GAZE/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$GAZE/Contents/Info.plist")"
IDENTITY="$(/usr/bin/codesign -dvv "$GAZE" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
[ -n "$IDENTITY" ] || { echo "Gaze.app isn't signed; build it first." >&2; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OUT/.installer-build"
for arch in arm64 x86_64; do
	xcrun swiftc -parse-as-library -swift-version 5 -O -target "$arch-apple-macos26.0" \
		"$HERE/InstallGaze.swift" -o "$OUT/.installer-build/install-$arch"
done
lipo -create "$OUT/.installer-build/install-arm64" "$OUT/.installer-build/install-x86_64" \
	-output "$APP/Contents/MacOS/Install Gaze"
rm -rf "$OUT/.installer-build"

# The field, the cream arrow and the folder, from the DMG artwork; Gaze's own icon.
(cd "$HERE/../DMG" && python3 -c "from pathlib import Path; import artwork; artwork.installer_art(Path('$APP/Contents/Resources'))")
cp "$GAZE/Contents/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
[ -f "$GAZE/Contents/Resources/Assets.car" ] && cp "$GAZE/Contents/Resources/Assets.car" "$APP/Contents/Resources/Assets.car"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>CFBundleIdentifier</key><string>com.gazeunlock.Gaze.installer</string>
	<key>CFBundleName</key><string>Install Gaze</string>
	<key>CFBundleDisplayName</key><string>Install Gaze</string>
	<key>CFBundleExecutable</key><string>Install Gaze</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>$VERSION</string>
	<key>CFBundleVersion</key><string>$BUILD</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundleIconName</key><string>AppIcon</string>
	<key>LSMinimumSystemVersion</key><string>26.0</string>
	<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

# A release (Developer ID) signature carries Apple's secure timestamp; notarization refuses one without.
TIMESTAMP=()
case "$IDENTITY" in "Developer ID Application: "*) TIMESTAMP=(--timestamp) ;; esac
/usr/bin/codesign --force --options runtime ${TIMESTAMP[@]+"${TIMESTAMP[@]}"} --sign "$IDENTITY" "$APP"
/usr/bin/codesign --verify --strict "$APP"
echo "$APP"
