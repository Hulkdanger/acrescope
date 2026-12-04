#!/bin/bash
# Serve the built Flutter web app so Chrome (or any browser) can load it correctly.
# This fixes "Unable to load asset: AssetManifest.json" when testing against the built app.
# Run ./scripts/build_web.sh first.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$PROJECT_ROOT/build/web"

if [ ! -f "$BUILD_DIR/index.html" ]; then
  echo "Error: Built web app not found at $BUILD_DIR"
  echo "Run: ./scripts/build_web.sh"
  exit 1
fi

if [ ! -f "$BUILD_DIR/AssetManifest.json" ] && [ ! -f "$BUILD_DIR/AssetManifest.bin" ]; then
  echo "Error: Asset manifest not found in build/web. Run: ./scripts/build_web.sh"
  exit 1
fi

cd "$BUILD_DIR"
echo "Serving build/web at http://localhost:8080"
echo "Open this URL in Chrome for testing. (Assets load from / so AssetManifest.json will be found.)"
echo "Press Ctrl+C to stop."
python3 -m http.server 8080 2>/dev/null || python -m SimpleHTTPServer 8080 2>/dev/null || npx -y serve -l 8080 .
