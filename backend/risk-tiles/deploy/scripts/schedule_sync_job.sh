#!/usr/bin/env bash
# Cloud Scheduler → HTTP POST to execute the Cloud Run Job (Firestore → PostGIS sync).
# Run after deploy_sync_job.sh. Grants roles/run.invoker on the job to the scheduler SA.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/common.sh"

SCHED_NAME="${SYNC_SCHEDULER_JOB_NAME:-risk-tiles-sync-schedule}"
JOB_NAME="${SYNC_JOB_NAME:-risk-tiles-sync}"
CRON="${SYNC_SCHEDULER_CRON:-0 */6 * * *}"

SA_ID="${SYNC_SCHEDULER_SA:-risk-tiles-sync-scheduler}"
SCHED_EMAIL="$(sync_scheduler_sa_email)"

if ! gcloud iam service-accounts describe "${SCHED_EMAIL}" --project="${GCP_PROJECT}" &>/dev/null; then
  gcloud iam service-accounts create "${SA_ID}" \
    --project="${GCP_PROJECT}" \
    --display-name="Risk tiles sync scheduler (Cloud Scheduler)"
fi

gcloud run jobs add-iam-policy-binding "${JOB_NAME}" \
  --region="${GCP_REGION}" \
  --project="${GCP_PROJECT}" \
  --member="serviceAccount:${SCHED_EMAIL}" \
  --role="roles/run.invoker" \
  --quiet

RUN_URI="https://${GCP_REGION}-run.googleapis.com/apis/run.googleapis.com/v1/namespaces/${GCP_PROJECT}/jobs/${JOB_NAME}:run"

if gcloud scheduler jobs describe "${SCHED_NAME}" --location="${GCP_REGION}" --project="${GCP_PROJECT}" &>/dev/null; then
  gcloud scheduler jobs update http "${SCHED_NAME}" \
    --location="${GCP_REGION}" \
    --project="${GCP_PROJECT}" \
    --schedule="${CRON}" \
    --uri="${RUN_URI}" \
    --http-method=POST \
    --time-zone="Etc/UTC" \
    --attempt-deadline=1800s \
    --message-body="{}" \
    --update-headers="Content-Type=application/json" \
    --oauth-service-account-email="${SCHED_EMAIL}" \
    --oauth-token-scope="https://www.googleapis.com/auth/cloud-platform"
  echo "Updated scheduler job ${SCHED_NAME}."
else
  gcloud scheduler jobs create http "${SCHED_NAME}" \
    --location="${GCP_REGION}" \
    --project="${GCP_PROJECT}" \
    --schedule="${CRON}" \
    --uri="${RUN_URI}" \
    --http-method=POST \
    --time-zone="Etc/UTC" \
    --attempt-deadline=1800s \
    --message-body="{}" \
    --headers="Content-Type=application/json" \
    --oauth-service-account-email="${SCHED_EMAIL}" \
    --oauth-token-scope="https://www.googleapis.com/auth/cloud-platform"
  echo "Created scheduler job ${SCHED_NAME}."
fi

echo "Manual run: gcloud scheduler jobs run ${SCHED_NAME} --location=${GCP_REGION} --project=${GCP_PROJECT}"
