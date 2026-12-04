#!/usr/bin/env bash
# Run the app pointed at the production HTTPS Martin (Cloud Run) for risk MVT
# tiles. Use this whenever the device may not be on the same Wi-Fi as the Mac
# — i.e. cellular, hotspot, coffee shop, demo to a remote stakeholder, etc.
#
# Why this exists separately from `run_local_martin_device.sh`:
#   * `RISK_TILES_PRODUCTION_URL` is only honoured for release/profile builds
#     (see risk_vector_map_config.dart). Plain `flutter run` is a debug build,
#     so we have to push the same URL through `RISK_TILES_URL`, which is
#     respected in every build mode.
#   * `RISK_TILES_LAN_HOST` (the other dev script) hard-codes your Mac's LAN
#     IP — that's what caused the `Code=-1001 The request timed out` storms
#     when the device wasn't on the same Wi-Fi as the laptop.
#
# Keep this URL in sync with scripts/build_production_risk_tiles.sh.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(cd "$SCRIPT_DIR/.." && pwd)"

# From https://risk-martin-bjj6exybwa-uc.a.run.app/catalog — layer id risk_tiles
RISK_TILES_URL='https://risk-martin-bjj6exybwa-uc.a.run.app/risk_tiles,risk_tiles_low_zoom/{z}/{x}/{y}'
RISK_TILES_CACHE_VERSION='2026-04-14'

echo "Using production Martin at ${RISK_TILES_URL%/risk_tiles/*}"
echo "(Risk MVT tiles will work on cellular / off-LAN devices.)"

exec flutter run \
  --dart-define=RISK_TILES_URL="${RISK_TILES_URL}" \
  --dart-define=RISK_TILES_CACHE_VERSION="${RISK_TILES_CACHE_VERSION}" \
  "$@"
