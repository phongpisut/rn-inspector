#!/bin/bash
# Builds the app and packages it as a drag-to-Applications installer: build/RNInspector-<version>.dmg
set -euo pipefail
cd "$(dirname "$0")"

NAME="RN Inspector"
./build-app.sh
APP="build/$NAME.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="build/RNInspector-$VERSION.dmg"
WORK=$(mktemp -d)
trap 'hdiutil detach "$WORK/mnt" -quiet 2>/dev/null || true; rm -rf "$WORK"' EXIT

# Staging folder: the app, a link to /Applications, the background, and the volume icon
mkdir -p "$WORK/stage/.background"
cp -R "$APP" "$WORK/stage/"
ln -s /Applications "$WORK/stage/Applications"
swift scripts/render-png.swift assets/dmg-background.svg "$WORK/stage/.background/background.tiff"

# Writable image so Finder can save the window layout
hdiutil create -quiet -srcfolder "$WORK/stage" -volname "$NAME" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg"
mkdir -p "$WORK/mnt"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$WORK/mnt" "$WORK/rw.dmg"

# Window layout (icon positions and background) through Finder. Skipped if Automation permission is denied.
if ! osascript <<OSA >/dev/null 2>&1
tell application "Finder"
  set d to (POSIX file "$WORK/mnt" as alias)
  open d
  set w to container window of d
  set current view of w to icon view
  set toolbar visible of w to false
  set statusbar visible of w to false
  set bounds of w to {200, 120, 860, 548}
  set o to icon view options of w
  set arrangement of o to not arranged
  set icon size of o to 112
  set text size of o to 12
  set background picture of o to file ".background:background.tiff" of d
  set position of item "$NAME.app" of d to {165, 205}
  set position of item "Applications" of d to {495, 205}
  update d without registering applications
  delay 1
  close w
end tell
OSA
then
  echo "note: Finder layout skipped (allow Terminal to control Finder in System Settings → Privacy → Automation for the styled window)"
fi
# Volume icon (after the Finder step, which drops it)
cp "$APP/Contents/Resources/AppIcon.icns" "$WORK/mnt/.VolumeIcon.icns"
SetFile -a C "$WORK/mnt" 2>/dev/null || true
sync
hdiutil detach -quiet "$WORK/mnt"

rm -f "$DMG"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG"
echo "Created $(pwd)/$DMG ($(du -h "$DMG" | cut -f1))"
