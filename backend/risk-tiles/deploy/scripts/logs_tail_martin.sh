#!/usr/bin/env bash
# Tail Cloud Run (Martin) logs — pass extra filters as needed.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/common.sh"
NAME="${MARTIN_SERVICE_NAME:-risk-martin}"

gcloud logging read \
  "resource.type=cloud_run_revision AND resource.labels.service_name=${NAME}" \
  --project="${GCP_PROJECT}" \
  --limit=50 \
  --format=json
