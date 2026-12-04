#!/usr/bin/env bash
# Local Xcode / device run with BOTH overlays working:
#   * Swarm sighting circles  (Firestore, fixed by `RAMSES_Locust_Type !=
#     'NO LOCUST'` filter in observation_repository.dart + composite index).
#   * Risk fill tiles         (MVT, served by the production HTTPS Martin on
#     Cloud Run — reachable from any network so neither the local Postgres +
#     Martin Docker stack nor your Mac's LAN IP need to be involved).
#
# This is the recommended way to do a local debug run on a physical iPhone /
# iPad / Android during development. It mirrors what `build_production_risk_tiles.sh`
# bakes into a release IPA — same URL, same cache version, just `flutter run`
# instead of `flutter build`.
#
# Why this exists *separately* from the older scripts in this folder:
#   * `run_local_martin_device.sh` only sets RISK_TILES_LAN_HOST. That assumes
#     `docker compose up` has been run in risk_tiles_backend/ AND that the
#     device is on the same Wi‑Fi as the Mac. If either of those isn't true
#     the risk overlay is silently skipped (probe → SocketException) while
#     sightings keep rendering — exactly the "risk tiles disappear" symptom
#     that keeps recurring.
#   * `run_production_tiles.sh` is functionally equivalent to this script but
#     is named for "demoing on cellular". Devs reading the script list often
#     skipped it for local work because "production" sounded wrong for a
#     dev loop. Same URL, friendlier name.
#
# Usage:
#   ./scripts/run_local_xcode.sh                       # auto-pick connected device
#   ./scripts/run_local_xcode.sh -d 00008110-001234ABCD   # specific device id
#   ./scripts/run_local_xcode.sh -d "Donald Trump"     # device by display name
#   ./scripts/run_local_xcode.sh --release             # release-mode local run
#
# Anything after the first `--` is forwarded to `flutter run` unchanged.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(cd "$SCRIPT_DIR/.." && pwd)"

# Keep these in lockstep with scripts/build_production_risk_tiles.sh.
# The composite source `risk_tiles,risk_tiles_low_zoom` makes Martin serve
# both the high-zoom (z 5-14) detailed grid and the z 0-4 rollup in the same
# tile response, so the risk overlay paints at every zoom level.
RISK_TILES_URL='https://risk-martin-bjj6exybwa-uc.a.run.app/risk_tiles,risk_tiles_low_zoom/{z}/{x}/{y}'
RISK_TILES_CACHE_VERSION='2026-04-14'

# Pre-flight: make sure Flutter is installed and at least one device is
# connected. We don't gate hard on the device listing (Flutter handles
# "no device" itself), but a friendly heads-up beats a 60 s VM-service wait.
if ! command -v flutter >/dev/null 2>&1; then
  echo "error: 'flutter' is not on PATH. Install Flutter and re-run." >&2
  exit 1
fi

DEVICES_OUT="$(flutter devices --machine 2>/dev/null || true)"
if [[ "${DEVICES_OUT}" == *'"platform"'* ]]; then
  DEVICE_COUNT="$(printf '%s' "${DEVICES_OUT}" | grep -c '"id"' || true)"
else
  DEVICE_COUNT=0
fi
if [[ "${DEVICE_COUNT}" -eq 0 ]]; then
  echo "warning: no Flutter-recognised devices detected. Plug in an iPhone" >&2
  echo "         (trust this computer), or boot a simulator with"           >&2
  echo "         'open -a Simulator'. Continuing anyway."                   >&2
fi

echo "[run_local_xcode] Risk tile URL : ${RISK_TILES_URL}"
echo "[run_local_xcode] Cache version : ${RISK_TILES_CACHE_VERSION}"
echo "[run_local_xcode] Mode          : debug (override with --release / --profile)"
echo

# `--dart-define=RISK_TILES_URL=...` is honoured in EVERY build mode, including
# the debug build that `flutter run` produces by default. RISK_TILES_PRODUCTION_URL
# is *not* — it's intentionally release/profile-only — so we have to use
# RISK_TILES_URL here.
exec flutter run \
  --dart-define=RISK_TILES_URL="${RISK_TILES_URL}" \
  --dart-define=RISK_TILES_CACHE_VERSION="${RISK_TILES_CACHE_VERSION}" \
  "$@"
