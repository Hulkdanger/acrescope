#!/usr/bin/env bash
# Service account + IAM for Martin Cloud Run (Cloud SQL socket + Secret Manager).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/common.sh"

SA_EMAIL="$(martin_sa_email)"
SA_ID="${MARTIN_RUN_SA:-risk-martin-run}"

if ! gcloud iam service-accounts describe "${SA_EMAIL}" --project="${GCP_PROJECT}" &>/dev/null; then
  gcloud iam service-accounts create "${SA_ID}" \
    --project="${GCP_PROJECT}" \
    --display-name="Risk Martin tile server (Cloud Run)"
fi

gcloud projects add-iam-policy-binding "${GCP_PROJECT}" \
  --member="serviceAccount:${SA_EMAIL}" \
  --role="roles/cloudsql.client" \
  --quiet

gcloud secrets add-iam-policy-binding "${DATABASE_SECRET_NAME}" \
  --project="${GCP_PROJECT}" \
  --member="serviceAccount:${SA_EMAIL}" \
  --role="roles/secretmanager.secretAccessor" \
  --quiet

echo "Martin runtime SA ready: ${SA_EMAIL}"
