#!/usr/bin/env bash
# Ordered deployment: APIs → Artifact Registry → secret → build/push → Martin → sync job → scheduler.
# Prereqs: Docker, gcloud auth, deploy/gcp.env, deploy/cloudsql.env with real MARTIN_PASSWORD.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/common.sh"

"${SCRIPT_DIR}/enable_apis.sh"
"${SCRIPT_DIR}/ensure_artifact_registry.sh"
"${SCRIPT_DIR}/create_database_url_secret.sh"
# --with-build: docker build/push then deploy (requires Docker running)
"${SCRIPT_DIR}/deploy_martin_cloud_run.sh" --with-build
"${SCRIPT_DIR}/deploy_sync_job.sh" --with-build
"${SCRIPT_DIR}/schedule_sync_job.sh"

echo ""
echo "Full GCP setup finished. Next:"
echo "  1. Open Martin /catalog, copy risk_tiles tile URL."
echo "  2. flutter build ipa/appbundle with RISK_TILES_PRODUCTION_URL and RISK_TILES_CACHE_VERSION."
echo "  3. gcloud run jobs execute ${SYNC_JOB_NAME} --region=${GCP_REGION} --project=${GCP_PROJECT} --wait"
