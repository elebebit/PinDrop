#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP="$PWD/build/PinDrop.app"
if [ ! -d /Applications/Xcode.app/Contents/Developer ]; then
  echo "未找到 /Applications/Xcode.app，请先安装完整的 Xcode。" >&2
  exit 1
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
CACHE_DIR=$(mktemp -d "${TMPDIR:-/tmp/}iphone-location-build.XXXXXX")
trap 'rm -rf "$CACHE_DIR"' EXIT
echo "正在生成应用图标…"
ICONSET="$CACHE_DIR/AppIcon.iconset"
mkdir -p "$ICONSET"
for SIZE in 16 32 128 256 512; do
  sips -z "$SIZE" "$SIZE" "$PWD/assets/app-icon.png" --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
  DOUBLE_SIZE=$((SIZE * 2))
  sips -z "$DOUBLE_SIZE" "$DOUBLE_SIZE" "$PWD/assets/app-icon.png" --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
echo "正在编译 PinDrop，请稍候…"
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc -module-cache-path "$CACHE_DIR" -parse-as-library -O main.swift -o "$APP/Contents/MacOS/iPhoneLocationTool" -framework SwiftUI -framework MapKit -framework AppKit
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>iPhoneLocationTool</string>
<key>CFBundleIdentifier</key><string>local.iphone.locationtool</string>
<key>CFBundleName</key><string>PinDrop</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "构建完成：$APP"
echo "双击该 App，或运行：open \"$APP\""
