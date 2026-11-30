#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
APP=dist/YouTube.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/YouTubeApp "$APP/Contents/MacOS/YouTube"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>YouTube</string>
  <key>CFBundleDisplayName</key><string>YouTube</string>
  <key>CFBundleIdentifier</key><string>local.youtube.app</string>
  <key>CFBundleExecutable</key><string>YouTube</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.entertainment</string>
</dict>
</plist>
PLIST

# App icon (logo.png if present, otherwise a red play button)
if [[ -f icon.swift ]]; then
  ICONSET=$(mktemp -d)/AppIcon.iconset
  mkdir -p "$ICONSET"
  swift icon.swift "$ICONSET" $([[ -f logo.png ]] && echo logo.png)
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

[[ -f logo.png ]] && cp logo.png "$APP/Contents/Resources/Logo.png"
xattr -cr "$APP"
codesign --force --deep --sign - "$APP"
echo "Built $APP"
