#!/bin/bash
# Build script for Flutter web that injects environment variables before building

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Change to project root
cd "$PROJECT_ROOT"

# Inject environment variables into index.html
echo "Injecting environment variables..."
"$SCRIPT_DIR/inject_env.sh"

# Run Flutter build for web with explicit base-href so assets (e.g. AssetManifest.json) load correctly
# Use --base-href "/" when serving from domain root, or e.g. --base-href "/demo/" for a subpath
echo "Building Flutter web app..."
flutter pub get
flutter build web --base-href "/" "$@"

echo "✓ Build complete! Output: build/web/"
echo "  Serve for Chrome testing: ./scripts/serve_web.sh"
