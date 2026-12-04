#!/usr/bin/env bash
# Enable APIs needed for Martin, sync job, Artifact Registry, Secret Manager, Scheduler.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/common.sh"

APIS=(
  run.googleapis.com
  artifactregistry.googleapis.com
  secretmanager.googleapis.com
  cloudscheduler.googleapis.com
  sqladmin.googleapis.com
  iam.googleapis.com
)

gcloud services enable "${APIS[@]}" --project="${GCP_PROJECT}"
echo "Enabled: ${APIS[*]}"
