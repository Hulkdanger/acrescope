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

export DOCKER_DEFAULT_PLATFORM=linux/amd64
docker buildx build \
  --platform linux/amd64 \
  -f deploy/Dockerfile.sync \
  -t "${SYNC_IMAGE}" \
  --push \
  .
echo "Pushed ${SYNC_IMAGE} (linux/amd64)"
