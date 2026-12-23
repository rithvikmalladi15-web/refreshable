#!/bin/sh
# Builds "Refreshable.app" next to this folder.
set -e
cd "$(dirname "$0")"
app="../Refreshable.app"
mkdir -p "$app/Contents/MacOS"
swiftc -O -target arm64-apple-macos14.0 -parse-as-library Data.swift Plan.swift Views.swift App.swift -o "$app/Contents/MacOS/Refreshable"
mkdir -p "$app/Contents/Resources"
swiftc -O -target arm64-apple-macos14.0 follow.swift -o "$app/Contents/Resources/follow"
codesign --force --sign - "$app/Contents/Resources/follow"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.refreshable.app</string>
<key>CFBundleName</key><string>Refreshable</string>
<key>CFBundleExecutable</key><string>Refreshable</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
echo "Built $app"
