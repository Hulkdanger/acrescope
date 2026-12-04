#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/common.sh"

if ! docker info &>/dev/null; then
  echo "ERROR: Docker is not running or not reachable."
  echo "Start Docker Desktop (or Colima / Rancher Desktop), then retry."
  exit 1
fi

cd "${BACKEND_ROOT}"
gcloud auth configure-docker "${AR_HOST}" --quiet

# Cloud Run runs linux/amd64. On Apple Silicon, plain docker build often produces a multi-arch
# OCI index; Cloud Run rejects manifests that do not list amd64/linux.
export DOCKER_DEFAULT_PLATFORM=linux/amd64
docker buildx build \
  --platform linux/amd64 \
  -f Dockerfile.martin \
  -t "${MARTIN_IMAGE}" \
  --push \
  .
echo "Pushed ${MARTIN_IMAGE} (linux/amd64)"

