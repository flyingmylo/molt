#!/bin/bash
# 不依赖 Xcode 的命令行构建：用 Command Line Tools 的 swiftc 编译，手工组装 .app 并做 ad-hoc 签名。
# 用法: Scripts/build_app.sh [输出目录] [--install]   默认产物 build/molt.app
#       --install  构建后复制到 /Applications/molt.app（会先退出正在运行的 molt）
# 环境: CONFIG=Debug|Release（默认 Release）, DEVELOPER_DIR（默认指向 Command Line Tools）,
#       TARGET（默认通用二进制 arm64 + x86_64；只构建本机架构可设 TARGET=arm64-apple-macos14.0）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="$ROOT/build"
INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    -h|--help) sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) OUT_DIR="$arg" ;;
  esac
done
CONFIG="${CONFIG:-Release}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"
TARGET="${TARGET:-arm64-apple-macos14.0 x86_64-apple-macos14.0}"
SDK="$(xcrun --show-sdk-path --sdk macosx)"

APP="$OUT_DIR/molt.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

OPT="-O"
[ "$CONFIG" = "Debug" ] && OPT="-Onone"

# swiftc 不支持一次编译多个 target，逐个编译后用 lipo 合并
BIN="$APP/Contents/MacOS/molt"
OBJDIR="$(mktemp -d)"
OBJS=()
for t in $TARGET; do
  o="$OBJDIR/molt-${t%%-*}"
  echo "▸ 编译 ($CONFIG, $t)"
  xcrun swiftc $OPT -parse-as-library -swift-version 5 \
    -target "$t" -sdk "$SDK" -module-name Molt \
    "$ROOT"/molt/Core/*.swift \
    "$ROOT"/molt/Model/*.swift \
    "$ROOT"/molt/Views/*.swift \
    "$ROOT"/molt/App.swift \
    -o "$o"
  OBJS+=("$o")
done
if [ "${#OBJS[@]}" -eq 1 ]; then mv "${OBJS[0]}" "$BIN"; else lipo -create "${OBJS[@]}" -output "$BIN"; fi
rm -rf "$OBJDIR"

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
echo "  运行: open \"$APP\"    安装: Scripts/build_app.sh --install"

if [ "$INSTALL" = 1 ]; then
  # 用 Apple Event 正常退出（转换中会弹确认框），不要 kill -9；然后整体替换，避免新旧文件混杂
  osascript -e 'tell application id "com.mylo.molt" to quit' >/dev/null 2>&1 || true
  sleep 1
  DEST=/Applications/molt.app
  [ -w /Applications ] || DEST="$HOME/Applications/molt.app"
  rm -rf "$DEST"
  ditto "$APP" "$DEST"
  echo "✓ 已安装: $DEST"
fi
