#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/common.sh"

if gcloud artifacts repositories describe "${AR_REPOSITORY}" \
  --location="${GCP_REGION}" \
  --project="${GCP_PROJECT}" &>/dev/null; then
  echo "Artifact Registry repo ${AR_REPOSITORY} already exists."
else
  gcloud artifacts repositories create "${AR_REPOSITORY}" \
    --repository-format=docker \
    --location="${GCP_REGION}" \
    --project="${GCP_PROJECT}" \
    --description="Risk tiles (Martin + sync) container images"
  echo "Created ${AR_REPOSITORY} in ${GCP_REGION}."
fi

gcloud auth configure-docker "${AR_HOST}" --quiet
