#!/bin/zsh

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_SVG="${1:-$ROOT_DIR/spruce.svg}"
OUTPUT_DIR="${2:-$ROOT_DIR/dist/icon-build}"
APP_ICON_NAME="AppIcon"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/spruce-icon.XXXXXX")"
ASSET_CATALOG_DIR="$WORK_DIR/Assets.xcassets"
APP_ICON_SET_DIR="$ASSET_CATALOG_DIR/$APP_ICON_NAME.appiconset"

cleanup() {
    rm -rf "$WORK_DIR"
}

trap cleanup EXIT

if ! command -v rsvg-convert >/dev/null 2>&1; then
    echo "rsvg-convert is required to build the app icon from SVG." >&2
    exit 1
fi

if ! command -v actool >/dev/null 2>&1; then
    echo "actool is required to compile the macOS asset catalog." >&2
    exit 1
fi

if [[ ! -f "$SOURCE_SVG" ]]; then
    echo "Icon source not found: $SOURCE_SVG" >&2
    exit 1
fi

mkdir -p "$OUTPUT_DIR"
mkdir -p "$APP_ICON_SET_DIR"

icon_specs=(
    "16 icon_16x16.png"
    "32 icon_16x16@2x.png"
    "32 icon_32x32.png"
    "64 icon_32x32@2x.png"
    "128 icon_128x128.png"
    "256 icon_128x128@2x.png"
    "256 icon_256x256.png"
    "512 icon_256x256@2x.png"
    "512 icon_512x512.png"
    "1024 icon_512x512@2x.png"
)

for spec in "${icon_specs[@]}"; do
    size="${spec%% *}"
    filename="${spec#* }"

    rsvg-convert \
        --width "$size" \
        --height "$size" \
        "$SOURCE_SVG" \
        --output "$APP_ICON_SET_DIR/$filename"
done

cat > "$APP_ICON_SET_DIR/Contents.json" <<EOF
{
  "images" : [
    { "filename" : "icon_16x16.png", "idiom" : "mac", "scale" : "1x", "size" : "16x16" },
    { "filename" : "icon_16x16@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "16x16" },
    { "filename" : "icon_32x32.png", "idiom" : "mac", "scale" : "1x", "size" : "32x32" },
    { "filename" : "icon_32x32@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "32x32" },
    { "filename" : "icon_128x128.png", "idiom" : "mac", "scale" : "1x", "size" : "128x128" },
    { "filename" : "icon_128x128@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "128x128" },
    { "filename" : "icon_256x256.png", "idiom" : "mac", "scale" : "1x", "size" : "256x256" },
    { "filename" : "icon_256x256@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "256x256" },
    { "filename" : "icon_512x512.png", "idiom" : "mac", "scale" : "1x", "size" : "512x512" },
    { "filename" : "icon_512x512@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "512x512" }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
EOF

actool \
    --compile "$OUTPUT_DIR" \
    --platform macosx \
    --minimum-deployment-target 13.0 \
    --app-icon "$APP_ICON_NAME" \
    --output-partial-info-plist "$WORK_DIR/partial-info.plist" \
    "$ASSET_CATALOG_DIR" >/dev/null

echo "Built app icon assets in $OUTPUT_DIR"
