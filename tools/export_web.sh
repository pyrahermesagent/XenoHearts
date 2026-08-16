#!/usr/bin/env bash
# Exports the XenoHeart web build (single-threaded, YouTube Playables ready).
#
# Usage: tools/export_web.sh [output_dir]
# Requires: godot 4.7.1 on PATH with matching export templates installed.
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-$PROJECT_DIR/build/web}"
GODOT_BIN="${GODOT_BIN:-godot}"

mkdir -p "$OUT_DIR"

echo "==> Importing resources (headless)"
"$GODOT_BIN" --headless --path "$PROJECT_DIR" --import

echo "==> Exporting Web build to $OUT_DIR"
"$GODOT_BIN" --headless --path "$PROJECT_DIR" --export-release "Web" "$OUT_DIR/index.html"

# The official YouTube Playables wrapper JS must sit next to index.html;
# Godot does not export non-resource files, so copy it in ourselves.
echo "==> Bundling YTGameSDK.js"
cp "$PROJECT_DIR/web/static/YTGameSDK.js" "$OUT_DIR/YTGameSDK.js"

echo "==> Export complete:"
ls -la "$OUT_DIR"
