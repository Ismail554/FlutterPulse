#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="FlutterPulse"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RES_DIR" /tmp/flutterpulse_modcache

CLANG_MODULE_CACHE_PATH=/tmp/flutterpulse_modcache swiftc \
  -O \
  -module-cache-path /tmp/flutterpulse_modcache \
  -target arm64-apple-macosx14.0 \
  -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -framework AppKit \
  -framework SwiftUI \
  -framework Network \
  -o "$MACOS_DIR/$APP_NAME" \
  "$ROOT_DIR"/Sources/*.swift

cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS/Info.plist"
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"
fi
if [[ -d "$ROOT_DIR/Resources/WebAdmin" ]]; then
  cp -R "$ROOT_DIR/Resources/WebAdmin" "$RES_DIR/WebAdmin"
fi

codesign --force --deep --sign - "$APP_BUNDLE"
echo "Built $APP_BUNDLE"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP_BUNDLE" "/Applications/$APP_NAME.app"
  echo "Installed /Applications/$APP_NAME.app"
fi
