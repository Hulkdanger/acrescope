#!/usr/bin/env bash
# Deploy Martin to Cloud Run. Use --with-build to docker build/push first (needs Docker running).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/common.sh"

WITH_BUILD=0
for arg in "$@"; do
  [[ "${arg}" == "--with-build" ]] && WITH_BUILD=1
done

if [[ "${WITH_BUILD}" -eq 1 ]]; then
  "${SCRIPT_DIR}/ensure_artifact_registry.sh"
  "${SCRIPT_DIR}/build_push_martin.sh"
fi

"${SCRIPT_DIR}/iam_martin_run.sh"

require_artifact_image "${MARTIN_IMAGE}" \
  "./deploy/scripts/ensure_artifact_registry.sh && ./deploy/scripts/build_push_martin.sh" \
  "deploy_martin_cloud_run.sh --with-build"

# Keep at least one warm instance so the *first* tile fetch after idle does
# not pay the Cloud Run cold-start tax (Postgres connect + Martin init can
# easily add 2-5s, which is the dominant cost the first time the user opens
# the map after some inactivity). Override at deploy time with the
# MARTIN_MIN_INSTANCES env var if you need to scale to zero for cost.
MIN="${MARTIN_MIN_INSTANCES:-1}"
MAX="${MARTIN_MAX_INSTANCES:-3}"
NAME="${MARTIN_SERVICE_NAME:-risk-martin}"

# --cpu-boost gives the container full CPU during startup so it can bind to PORT in time
# (Postgres connect + Martin init); this — not disabling throttling — is what protects
# cold-start reliability. We deliberately leave CPU throttling ON (the gcloud default) so
# Cloud Run uses request-based billing: CPU is billed only while serving a tile, not for the
# whole instance lifetime. Disabling throttling (--no-cpu-throttling) switches to
# instance-based billing and bills a full vCPU during idle keepalive windows — that caused a
# large bill spike under real traffic, with no benefit to tile-serving latency.
# Startup probe: allow several minutes for Postgres (Cloud SQL socket) + Martin init.
gcloud run deploy "${NAME}" \
  --image="${MARTIN_IMAGE}" \
  --region="${GCP_REGION}" \
  --project="${GCP_PROJECT}" \
  --port=3000 \
  --cpu=1 \
  --memory=1Gi \
  --cpu-boost \
  --startup-probe=initialDelaySeconds=5,timeoutSeconds=5,periodSeconds=5,failureThreshold=60,tcpSocket.port=3000 \
  --min-instances="${MIN}" \
  --max-instances="${MAX}" \
  --service-account="$(martin_sa_email)" \
  --set-secrets="DATABASE_URL=${DATABASE_SECRET_NAME}:latest" \
  --set-env-vars="PGSSLMODE=disable,MARTIN_PG_SSLMODE=disable" \
  --add-cloudsql-instances="${CLOUDSQL_CONNECTION_NAME}" \
  --allow-unauthenticated \
  --ingress=all \
  --quiet

URL="$(gcloud run services describe "${NAME}" \
  --region="${GCP_REGION}" \
  --project="${GCP_PROJECT}" \
  --format='value(status.url)')"

echo ""
echo "Martin URL: ${URL}"
echo "Smoke test: open ${URL}/catalog"
echo "Tile template: copy the risk_tiles entry (with {z}/{x}/{y}) for RISK_TILES_PRODUCTION_URL."

# ----------------------------------------------------------------------------
# Tile caching (recommended next step — not done here)
# ----------------------------------------------------------------------------
# Martin does NOT emit Cache-Control / ETag headers in this repo. To make
# repeat tile fetches free for the user, front this Cloud Run service with
# Cloud CDN and set a long-lived Cache-Control:
#
#   1. gcloud compute backend-services create risk-martin-be \
#        --global --enable-cdn \
#        --custom-response-header="Cache-Control: public, max-age=86400, \
#         stale-while-revalidate=604800"
#   2. Bind it to an external HTTPS LB pointing at this Cloud Run service.
#   3. Update RISK_TILES_PRODUCTION_URL to the LB hostname.
#
# Pair with --dart-define=RISK_TILES_PATH_VERSIONING=true so cache busts use
# /v<N>/ path segments (set up an LB URL-mask that strips /v<N> before
# forwarding to Martin) instead of the legacy ?v=… query string. Path
# versioning is the only form that survives shared CDN caches.
