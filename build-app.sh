#!/bin/bash
# Builds a release binary and wraps it in a double-clickable .app bundle.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="build/Glimmer Deep.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/GlimmerDeep "$APP/Contents/MacOS/GlimmerDeep"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Glimmer Deep</string>
    <key>CFBundleDisplayName</key><string>Glimmer Deep</string>
    <key>CFBundleIdentifier</key><string>local.glimmerdeep</string>
    <key>CFBundleExecutable</key><string>GlimmerDeep</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>12.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
</dict>
</plist>
EOF

echo "Built $APP"
