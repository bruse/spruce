#!/bin/zsh

set -euo pipefail

PRODUCT_NAME="Spruce"
CLI_NAME="spruce"
TARGET_APP_DIR="$HOME/Applications/$PRODUCT_NAME.app"
CLI_BIN_DIR="${XDG_BIN_HOME:-$HOME/.local/bin}"
CLI_BIN_PATH="$CLI_BIN_DIR/$CLI_NAME"

rm -rf "$TARGET_APP_DIR"
rm -f "$CLI_BIN_PATH"

echo "Removed $TARGET_APP_DIR"
echo "Removed $CLI_BIN_PATH"
