#!/usr/bin/env bash
# Create/update sync Cloud Run Job. Use --with-build to docker build/push first (needs Docker running).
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
  "${SCRIPT_DIR}/build_push_sync.sh"
fi

"${SCRIPT_DIR}/iam_sync_job.sh"

require_artifact_image "${SYNC_IMAGE}" \
  "./deploy/scripts/ensure_artifact_registry.sh && ./deploy/scripts/build_push_sync.sh" \
  "deploy_sync_job.sh --with-build"

NAME="${SYNC_JOB_NAME:-risk-tiles-sync}"

if gcloud run jobs describe "${NAME}" \
  --region="${GCP_REGION}" \
  --project="${GCP_PROJECT}" &>/dev/null; then
  gcloud run jobs update "${NAME}" \
    --image="${SYNC_IMAGE}" \
    --region="${GCP_REGION}" \
    --project="${GCP_PROJECT}" \
    --tasks=1 \
    --max-retries=2 \
    --task-timeout=3600 \
    --service-account="$(sync_job_sa_email)" \
    --set-secrets="DATABASE_URL=${DATABASE_SECRET_NAME}:latest" \
    --set-env-vars="FIRESTORE_COLLECTION=riskTiles,GCLOUD_PROJECT=${GCP_PROJECT}" \
    --set-cloudsql-instances="${CLOUDSQL_CONNECTION_NAME}" \
    --quiet
else
  gcloud run jobs create "${NAME}" \
    --image="${SYNC_IMAGE}" \
    --region="${GCP_REGION}" \
    --project="${GCP_PROJECT}" \
    --tasks=1 \
    --max-retries=2 \
    --task-timeout=3600 \
    --service-account="$(sync_job_sa_email)" \
    --set-secrets="DATABASE_URL=${DATABASE_SECRET_NAME}:latest" \
    --set-env-vars="FIRESTORE_COLLECTION=riskTiles,GCLOUD_PROJECT=${GCP_PROJECT}" \
    --set-cloudsql-instances="${CLOUDSQL_CONNECTION_NAME}" \
    --quiet
fi

echo ""
echo "Run once: gcloud run jobs execute ${NAME} --region=${GCP_REGION} --project=${GCP_PROJECT} --wait"
