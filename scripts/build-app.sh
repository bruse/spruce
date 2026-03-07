#!/bin/zsh

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PRODUCT_NAME="Spruce"
CONFIGURATION="${CONFIGURATION:-debug}"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/$PRODUCT_NAME.app"
ICON_SOURCE_PATH="$ROOT_DIR/spruce.svg"
BIN_DIR="$(cd "$ROOT_DIR" && swift build -c "$CONFIGURATION" --show-bin-path)"
BIN_PATH="$BIN_DIR/$PRODUCT_NAME"
IDENTITY="${CODESIGN_IDENTITY:--}"

cd "$ROOT_DIR"
swift build -c "$CONFIGURATION"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

cp "$ROOT_DIR/Config/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/$PRODUCT_NAME"

if [[ -f "$ICON_SOURCE_PATH" ]]; then
    "$ROOT_DIR/scripts/build-icon.sh" "$ICON_SOURCE_PATH" "$APP_DIR/Contents/Resources"
fi

codesign \
    --force \
    --deep \
    --sign "$IDENTITY" \
    "$APP_DIR"

echo "Built $APP_DIR"
