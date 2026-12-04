#!/bin/bash
# 不依赖 Xcode 的命令行构建：用 Command Line Tools 的 swiftc 编译，手工组装 .app 并做 ad-hoc 签名。
# 用法: Scripts/build_app.sh [输出目录]        默认 build/molt.app
# 环境: CONFIG=Debug|Release（默认 Release）, DEVELOPER_DIR（默认指向 Command Line Tools）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${1:-$ROOT/build}"
CONFIG="${CONFIG:-Release}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"
TARGET="${TARGET:-$(uname -m)-apple-macos14.0}"
SDK="$(xcrun --show-sdk-path --sdk macosx)"

APP="$OUT_DIR/molt.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

OPT="-O"
[ "$CONFIG" = "Debug" ] && OPT="-Onone"

echo "▸ 编译 ($CONFIG, $TARGET)"
xcrun swiftc $OPT -parse-as-library -swift-version 5 \
  -target "$TARGET" -sdk "$SDK" -module-name Molt \
  "$ROOT"/molt/Core/*.swift \
  "$ROOT"/molt/Model/*.swift \
  "$ROOT"/molt/Views/*.swift \
  "$ROOT"/molt/App.swift \
  -o "$APP/Contents/MacOS/molt"

echo "▸ Info.plist"
sed -e 's/\$(EXECUTABLE_NAME)/molt/g' \
    -e 's/\$(PRODUCT_BUNDLE_IDENTIFIER)/com.mylo.molt/g' \
    -e 's/\$(PRODUCT_NAME)/molt/g' \
    -e 's/\$(MARKETING_VERSION)/1.0/g' \
    -e 's/\$(CURRENT_PROJECT_VERSION)/1/g' \
    -e 's/\$(MACOSX_DEPLOYMENT_TARGET)/14.0/g' \
    "$ROOT/Configuration/Info.plist" > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "▸ 图标"
ICONSET="$(mktemp -d)/AppIcon.iconset"
cp -R "$ROOT/molt/Assets.xcassets/AppIcon.appiconset" "$ICONSET"
rm -f "$ICONSET/Contents.json"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"

echo "▸ ad-hoc 签名"
codesign --force --sign - --timestamp=none "$APP"

echo "✓ 构建完成: $APP"
echo "  运行: open \"$APP\"    安装到「应用程序」: cp -R \"$APP\" /Applications/"
