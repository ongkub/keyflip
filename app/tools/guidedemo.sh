#!/bin/bash
# See guidedemo.swift.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="$ROOT/app/build/KeyFlip Guide Demo.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ROOT/app/build/module-cache"
swiftc -module-cache-path "$ROOT/app/build/module-cache" -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos13.0" "$ROOT/app/Sources/PermissionGuide.swift" "$ROOT/app/tools/guidedemo.swift" -o "$APP/Contents/MacOS/GuideDemo"
cp "$ROOT/app/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.keyflip.guidedemo</string><key>CFBundleName</key><string>KeyFlip Guide Demo</string><key>CFBundleExecutable</key><string>GuideDemo</string><key>CFBundleIconFile</key><string>AppIcon</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/><key>LSMinimumSystemVersion</key><string>13.0</string></dict></plist>
PLIST
codesign --force --sign - "$APP"
if [ "${1:-}" = "pictures" ]; then "$APP/Contents/MacOS/GuideDemo" "$@"; else open -n "$APP" --args "$@"; fi
