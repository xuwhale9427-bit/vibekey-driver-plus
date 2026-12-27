#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
app=build/VibeActions.app
mkdir -p "$app/Contents/MacOS"
clang -fobjc-arc -framework Cocoa -framework Carbon -framework ApplicationServices Helper/actions.m -o "$app/Contents/MacOS/VibeActions"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.vibekey.Actions</string>
<key>CFBundleExecutable</key><string>VibeActions</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
