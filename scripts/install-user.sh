#!/bin/zsh

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PRODUCT_NAME="Spruce"
CLI_NAME="spruce"
SOURCE_APP_DIR="$ROOT_DIR/dist/$PRODUCT_NAME.app"
TARGET_APP_DIR="$HOME/Applications/$PRODUCT_NAME.app"
CLI_BIN_DIR="${XDG_BIN_HOME:-$HOME/.local/bin}"
CLI_BIN_PATH="$CLI_BIN_DIR/$CLI_NAME"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

echo "Building $PRODUCT_NAME.app"
"$ROOT_DIR/scripts/build-app.sh"

if [[ ! -d "$SOURCE_APP_DIR" ]]; then
    echo "Build did not produce $SOURCE_APP_DIR" >&2
    exit 1
fi

mkdir -p "$(dirname "$TARGET_APP_DIR")"
rm -rf "$TARGET_APP_DIR"
ditto "$SOURCE_APP_DIR" "$TARGET_APP_DIR"

mkdir -p "$CLI_BIN_DIR"
cat > "$CLI_BIN_PATH" <<EOF
#!/bin/zsh
set -euo pipefail

APP_EXECUTABLE="\$HOME/Applications/$PRODUCT_NAME.app/Contents/MacOS/$PRODUCT_NAME"

if [[ ! -x "\$APP_EXECUTABLE" ]]; then
    echo "$PRODUCT_NAME is not installed at \$HOME/Applications/$PRODUCT_NAME.app" >&2
    exit 1
fi

"\$APP_EXECUTABLE" "\$@" >/dev/null 2>&1 &!
EOF
chmod 755 "$CLI_BIN_PATH"

if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -f "$TARGET_APP_DIR" >/dev/null
fi

echo "Installed app bundle to $TARGET_APP_DIR"
echo "Installed CLI launcher to $CLI_BIN_PATH"

if [[ ":$PATH:" != *":$CLI_BIN_DIR:"* ]]; then
    echo
    echo "Add $CLI_BIN_DIR to PATH to launch '$CLI_NAME' from any shell."
fi
