#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

helper="$1/Contents/Helpers/MyDraw Runner.app"
mkdir -p "$helper/Contents/MacOS"

xcrun --sdk macosx swiftc -O -target arm64-apple-macos14.0 \
    ExcalidrawZ/SidebarTrailing/Harness/HarnessRunnerProtocol.swift \
    script/MyDrawRunner/main.swift -o "$helper/Contents/MacOS/MyDrawRunner"

cat > "$helper/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.mydraw.desktop.runner</string>
    <key>CFBundleExecutable</key><string>MyDrawRunner</string>
    <key>CFBundleName</key><string>MyDraw Runner</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleDocumentTypes</key>
    <array><dict>
        <key>CFBundleTypeName</key><string>MyDraw Runner Ticket</string>
        <key>CFBundleTypeExtensions</key><array><string>mydraw-runner-ticket</string></array>
        <key>CFBundleTypeRole</key><string>Viewer</string>
        <key>LSHandlerRank</key><string>None</string>
    </dict></array>
    <key>LSBackgroundOnly</key><true/>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$helper"
