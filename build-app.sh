#!/bin/bash
# Builds "RN Inspector.app" into ./build. Usage: ./build-app.sh [--open]
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
APP="build/RN Inspector.app"
rm -rf build/*"'s RN Inspector.app"   # old bundle name
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/RNInspector "$APP/Contents/MacOS/RNInspector"
# The component catalog is intentionally NOT bundled (private per org); load it at runtime, see README.
swift scripts/render-icon.swift assets/AppIcon.svg "$APP/Contents/Resources/AppIcon.icns"

APP_VERSION="${APP_VERSION:-1.0}"; BUILD_NUMBER="${BUILD_NUMBER:-1}"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>RN Inspector</string>
  <key>CFBundleDisplayName</key><string>RN Inspector</string>
  <key>CFBundleIdentifier</key><string>local.rninspector</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>RNInspector</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$APP_VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSAppTransportSecurity</key>
  <dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $(pwd)/$APP"
[[ "${1:-}" == "--open" ]] && open "$APP"
exit 0
