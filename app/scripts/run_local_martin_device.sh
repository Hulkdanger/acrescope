#!/usr/bin/env bash
# Run the app with Martin reachable from a physical iPhone/Android on the same Wi‑Fi.
#
# Two modes, picked automatically:
#   1. If a local Martin is listening on the Mac at :3000 (i.e. you've run
#      `docker compose up` in risk_tiles_backend/) AND we can detect a LAN IP,
#      point the device at it via RISK_TILES_LAN_HOST.
#   2. Otherwise, fall back to the production HTTPS Martin on Cloud Run via
#      RISK_TILES_URL — this is always reachable (Wi‑Fi or cellular) and means
#      "I forgot to start the docker stack" no longer manifests as
#      `[RiskVectorMapConfig] probe SOCKET ERROR Connection refused` followed
#      by missing risk tiles.
#
# Set FORCE_LOCAL_MARTIN=1 in the env to disable the auto-fallback and fail
# loudly if Martin isn't up (useful when you specifically want to test
# changes to the local tile pipeline).

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(cd "$SCRIPT_DIR/.." && pwd)"

# Kept in lockstep with run_local_xcode.sh and build_production_risk_tiles.sh.
PRODUCTION_TILES_URL='https://risk-martin-bjj6exybwa-uc.a.run.app/risk_tiles,risk_tiles_low_zoom/{z}/{x}/{y}'
PRODUCTION_CACHE_VERSION='2026-04-14'

# Prefer en0 (Wi‑Fi on many Macs); fall back to en1.
HOST="${RISK_TILES_LAN_HOST:-}"
if [[ -z "${HOST}" ]]; then
  HOST="$(ipconfig getifaddr en0 2>/dev/null || true)"
fi
if [[ -z "${HOST}" ]]; then
  HOST="$(ipconfig getifaddr en1 2>/dev/null || true)"
fi

# Decide whether the local Martin is actually reachable from this Mac.
local_martin_up() {
  # nc -z is portable on macOS and exits 0 on a successful TCP connect within
  # the budget. Sub-second so the script stays snappy when Docker is down.
  if command -v nc >/dev/null 2>&1; then
    nc -z -w 1 127.0.0.1 3000 >/dev/null 2>&1
    return $?
  fi
  # Fallback: /dev/tcp built-in (bash). Works on macOS bash 3.2.
  (timeout 1 bash -c 'cat </dev/null >/dev/tcp/127.0.0.1/3000') >/dev/null 2>&1
}

if [[ -n "${HOST}" ]] && local_martin_up; then
  echo "[run_local_martin_device] Local Martin reachable at 127.0.0.1:3000"
  echo "[run_local_martin_device] Device will hit http://${HOST}:3000/risk_tiles,risk_tiles_low_zoom/{z}/{x}/{y}"
  echo "[run_local_martin_device] (Device must be on the same Wi-Fi as this Mac.)"
  exec flutter run --dart-define=RISK_TILES_LAN_HOST="${HOST}" "$@"
fi

if [[ "${FORCE_LOCAL_MARTIN:-0}" == "1" ]]; then
  echo "error: FORCE_LOCAL_MARTIN=1 but Martin is not listening on 127.0.0.1:3000." >&2
  echo "       Start the stack with:" >&2
  echo "         cd risk_tiles_backend && docker compose up -d" >&2
  echo "       Then re-run this script." >&2
  exit 1
fi

cat <<EOF
[run_local_martin_device] Local Martin NOT reachable on 127.0.0.1:3000.
                          Falling back to the production HTTPS Martin so the
                          risk overlay still renders alongside swarm sightings.

                          To use the local Docker stack instead:
                            cd risk_tiles_backend && docker compose up -d
                            ./scripts/run_local_martin_device.sh

                          Production URL : ${PRODUCTION_TILES_URL}
EOF

exec flutter run \
  --dart-define=RISK_TILES_URL="${PRODUCTION_TILES_URL}" \
  --dart-define=RISK_TILES_CACHE_VERSION="${PRODUCTION_CACHE_VERSION}" \
  "$@"
