#!/usr/bin/env bash
# shellcheck source=deploy/scripts/common.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
BACKEND_ROOT="$(cd "${DEPLOY_DIR}/.." && pwd)"

if [[ ! -f "${DEPLOY_DIR}/gcp.env" ]]; then
  echo "Missing ${DEPLOY_DIR}/gcp.env — copy deploy/gcp.env.example and edit."
  exit 1
fi

# shellcheck source=/dev/null
source "${DEPLOY_DIR}/gcp.env"

: "${GCP_PROJECT:?}"
: "${GCP_REGION:?}"
: "${AR_REPOSITORY:?}"
: "${CLOUDSQL_CONNECTION_NAME:?}"
: "${DATABASE_SECRET_NAME:?}"

export AR_HOST="${GCP_REGION}-docker.pkg.dev"
export MARTIN_IMAGE="${AR_HOST}/${GCP_PROJECT}/${AR_REPOSITORY}/risk-martin:${MARTIN_IMAGE_TAG:-v1}"
export SYNC_IMAGE="${AR_HOST}/${GCP_PROJECT}/${AR_REPOSITORY}/risk-tiles-sync:${SYNC_IMAGE_TAG:-v1}"

martin_sa_email() { echo "${MARTIN_RUN_SA:-risk-martin-run}@${GCP_PROJECT}.iam.gserviceaccount.com"; }
sync_job_sa_email() { echo "${SYNC_JOB_SA:-risk-tiles-sync-job}@${GCP_PROJECT}.iam.gserviceaccount.com"; }
sync_scheduler_sa_email() { echo "${SYNC_SCHEDULER_SA:-risk-tiles-sync-scheduler}@${GCP_PROJECT}.iam.gserviceaccount.com"; }

# Returns 0 if the tag exists in Artifact Registry (describe, else tags list).
artifact_image_in_registry() {
  local image_ref="$1"
  if [[ "${SKIP_ARTIFACT_IMAGE_CHECK:-}" == "1" ]]; then
    return 0
  fi
  if gcloud artifacts docker images describe "${image_ref}" \
    --project="${GCP_PROJECT}" &>/dev/null; then
    return 0
  fi
  # Fallback: some gcloud/API quirks; list tags on the package path (strip :tag).
  local pkg="${image_ref%:*}"
  local tag="${image_ref##*:}"
  gcloud artifacts docker tags list "${pkg}" \
    --project="${GCP_PROJECT}" \
    --format="value(tag)" 2>/dev/null | grep -qxF "${tag}"
}

# Fails fast if the image was never pushed (avoids opaque Cloud Run "image not found").
# Optional third arg: hint line for ./deploy/scripts/… --with-build
require_artifact_image() {
  local image_ref="$1"
  local build_hint="$2"
  local with_build_hint="${3:-}"
  if artifact_image_in_registry "${image_ref}"; then
    return 0
  fi
  echo "" >&2
  echo "ERROR: No image in Artifact Registry:" >&2
  echo "  ${image_ref}" >&2
  echo "" >&2
  echo "Start Docker, then build and push, then re-run deploy:" >&2
  echo "  ${build_hint}" >&2
  echo "" >&2
  if [[ -n "${with_build_hint}" ]]; then
    echo "Or one command (from risk_tiles_backend/):" >&2
    echo "  ./deploy/scripts/${with_build_hint}" >&2
    echo "" >&2
  fi
  exit 1
}
