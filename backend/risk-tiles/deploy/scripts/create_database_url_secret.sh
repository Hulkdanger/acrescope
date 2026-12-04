#!/usr/bin/env bash
# Build postgres:// URL (Unix socket) with URL-encoded password and store in Secret Manager.
# Requires: deploy/gcp.env + deploy/cloudsql.env (MARTIN_USER, MARTIN_PASSWORD, etc.)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/common.sh"

CLOUDSQL_ENV="${BACKEND_ROOT}/deploy/cloudsql.env"
if [[ ! -f "${CLOUDSQL_ENV}" ]]; then
  echo "Missing ${CLOUDSQL_ENV} — copy deploy/cloudsql.env.example and set MARTIN_PASSWORD."
  exit 1
fi

set -a
# shellcheck source=/dev/null
source "${CLOUDSQL_ENV}"
set +a

: "${MARTIN_USER:?Set MARTIN_USER in cloudsql.env}"
: "${MARTIN_PASSWORD:?Set MARTIN_PASSWORD in cloudsql.env}"
: "${CLOUDSQL_CONNECTION_NAME:?Set CLOUDSQL_CONNECTION_NAME in gcp.env}"

export CLOUDSQL_CONNECTION_NAME MARTIN_USER MARTIN_PASSWORD

CONN="$(python3 - <<PY
import os, urllib.parse
user = os.environ["MARTIN_USER"]
password = os.environ["MARTIN_PASSWORD"]
conn_name = os.environ["CLOUDSQL_CONNECTION_NAME"]
enc = urllib.parse.quote(password, safe="")
# Cloud Run + Cloud SQL Unix socket. Martin/libpq may still try TLS (ssl_mode=Prefer) unless
# sslmode=disable is in the URL — otherwise: "TLS handshake: invalid dns name".
print(
    f"postgres://{user}:{enc}@/gis?host=/cloudsql/{conn_name}&sslmode=disable",
    end="",
)
PY
)"

export CONN

if gcloud secrets describe "${DATABASE_SECRET_NAME}" --project="${GCP_PROJECT}" &>/dev/null; then
  echo -n "${CONN}" | gcloud secrets versions add "${DATABASE_SECRET_NAME}" \
    --project="${GCP_PROJECT}" \
    --data-file=-
  echo "Added new version to secret ${DATABASE_SECRET_NAME}."
else
  echo -n "${CONN}" | gcloud secrets create "${DATABASE_SECRET_NAME}" \
    --project="${GCP_PROJECT}" \
    --data-file=- \
    --replication-policy=automatic
  echo "Created secret ${DATABASE_SECRET_NAME}."
fi

echo "Done. Cloud Run should reference --set-secrets=DATABASE_URL=${DATABASE_SECRET_NAME}:latest"
