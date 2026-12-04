#!/usr/bin/env bash
# Release builds with Martin MVT tiles from Cloud Run (risk_tiles layer).
# Edit RISK_TILES_PRODUCTION_URL / CACHE_VER below when the tile host or data generation changes.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(cd "$SCRIPT_DIR/.." && pwd)"

# From https://risk-martin-bjj6exybwa-uc.a.run.app/catalog — layer id risk_tiles
RISK_TILES_PRODUCTION_URL='https://risk-martin-bjj6exybwa-uc.a.run.app/risk_tiles,risk_tiles_low_zoom/{z}/{x}/{y}'
RISK_TILES_CACHE_VERSION='2026-04-14'

DEFINES=(
  "--dart-define=RISK_TILES_PRODUCTION_URL=${RISK_TILES_PRODUCTION_URL}"
  "--dart-define=RISK_TILES_CACHE_VERSION=${RISK_TILES_CACHE_VERSION}"
)

TARGET="${1:-ipa}"

flutter pub get

case "$TARGET" in
  ipa)
    flutter build ipa "${DEFINES[@]}" "${@:2}"
    ;;
  appbundle)
    flutter build appbundle --obfuscate --split-debug-info=build/symbols "${DEFINES[@]}" "${@:2}"
    ;;
  apk)
    flutter build apk --obfuscate --split-debug-info=build/symbols "${DEFINES[@]}" "${@:2}"
    ;;
  *)
    echo "Usage: $0 [ipa|appbundle|apk] [extra flutter args...]"
    echo "Bakes RISK_TILES_PRODUCTION_URL and RISK_TILES_CACHE_VERSION for release/profile MVT tiles."
    exit 1
    ;;
esac

echo "Done. Bump RISK_TILES_CACHE_VERSION in this script after major tile data updates, then rebuild."
