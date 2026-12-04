#!/bin/bash
# Run script for Flutter web development that injects environment variables before running.
# Ensures assets (e.g. AssetManifest.json) are available so the app loads in Chrome.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Change to project root
cd "$PROJECT_ROOT"

# Optional: clean build to fix "Unable to load asset: AssetManifest.json"
if [ -n "${FLUTTER_CLEAN:-}" ]; then
  echo "Cleaning build (FLUTTER_CLEAN is set)..."
  flutter clean
fi

# Ensure dependencies and asset manifest are up to date
echo "Getting dependencies..."
flutter pub get

# Inject environment variables into index.html
echo "Injecting environment variables..."
"$SCRIPT_DIR/inject_env.sh"

# Run Flutter for web (use the URL Flutter prints; wait for first compile before using the app)
echo "Running Flutter web app..."
echo "  If you see 'Unable to load asset: AssetManifest.json', run: FLUTTER_CLEAN=1 $0"
flutter run -d chrome "$@"
