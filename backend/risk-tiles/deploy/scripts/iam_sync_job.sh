#!/usr/bin/env bash
# Service account + IAM for Firestore → Postgres sync job.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/common.sh"

SA_EMAIL="$(sync_job_sa_email)"
SA_ID="${SYNC_JOB_SA:-risk-tiles-sync-job}"

if ! gcloud iam service-accounts describe "${SA_EMAIL}" --project="${GCP_PROJECT}" &>/dev/null; then
  gcloud iam service-accounts create "${SA_ID}" \
    --project="${GCP_PROJECT}" \
    --display-name="Risk tiles Firestore sync (Cloud Run Job)"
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

# Firebase Admin SDK reads Firestore (read-only sync source)
gcloud projects add-iam-policy-binding "${GCP_PROJECT}" \
  --member="serviceAccount:${SA_EMAIL}" \
  --role="roles/datastore.viewer" \
  --quiet

echo "Sync job SA ready: ${SA_EMAIL}"
