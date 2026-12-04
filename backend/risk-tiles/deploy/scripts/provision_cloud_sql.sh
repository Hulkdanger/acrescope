#!/usr/bin/env bash
# Create or update a Google Cloud SQL for PostgreSQL 15 instance, database `gis`,
# and user `martin`. Does NOT apply schema — run apply_risk_schema_cloud_sql.sh after.
#
# Prerequisites:
#   gcloud auth login
#   gcloud config set project "$GCP_PROJECT"
#   APIs enabled: sqladmin.googleapis.com
#
# Usage:
#   cd risk_tiles_backend
#   cp deploy/cloudsql.env.example deploy/cloudsql.env   # edit values
#   set -a && source deploy/cloudsql.env && set +a
#   ./deploy/scripts/provision_cloud_sql.sh

set -euo pipefail

: "${GCP_PROJECT:?Set GCP_PROJECT (e.g. source deploy/cloudsql.env)}"
: "${GCP_REGION:?Set GCP_REGION}"
: "${CLOUDSQL_INSTANCE:?Set CLOUDSQL_INSTANCE}"
: "${CLOUDSQL_TIER:?Set CLOUDSQL_TIER}"
: "${MARTIN_USER:?Set MARTIN_USER}"
: "${MARTIN_PASSWORD:?Set MARTIN_PASSWORD}"
: "${POSTGRES_ADMIN_PASSWORD:?Set POSTGRES_ADMIN_PASSWORD (postgres superuser — needed to apply schema)}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

gcloud config set project "$GCP_PROJECT" >/dev/null

if gcloud sql instances describe "$CLOUDSQL_INSTANCE" --project="$GCP_PROJECT" >/dev/null 2>&1; then
  echo "[provision] Instance '$CLOUDSQL_INSTANCE' already exists — skipping create."
else
  echo "[provision] Creating Cloud SQL instance (PostgreSQL 15)…"
  gcloud sql instances create "$CLOUDSQL_INSTANCE" \
    --project="$GCP_PROJECT" \
    --database-version=POSTGRES_15 \
    --tier="$CLOUDSQL_TIER" \
    --region="$GCP_REGION" \
    --storage-type=SSD \
    --storage-size=10GB \
    --availability-type=zonal \
    --backup-start-time=03:00 \
    --maintenance-window-day=SUN \
    --maintenance-window-hour=4
fi

echo "[provision] Waiting for instance to be RUNNABLE…"
for _ in $(seq 1 90); do
  state=$(gcloud sql instances describe "$CLOUDSQL_INSTANCE" --project="$GCP_PROJECT" --format="value(state)" 2>/dev/null || echo "UNKNOWN")
  if [[ "$state" == "RUNNABLE" ]]; then
    break
  fi
  echo "  state=$state (sleep 20s)…"
  sleep 20
done
state=$(gcloud sql instances describe "$CLOUDSQL_INSTANCE" --project="$GCP_PROJECT" --format="value(state)")
if [[ "$state" != "RUNNABLE" ]]; then
  echo "[provision] ERROR: instance state is $state (expected RUNNABLE)."
  exit 1
fi

if ! gcloud sql databases list --instance="$CLOUDSQL_INSTANCE" --project="$GCP_PROJECT" --format="value(name)" | grep -qx 'gis'; then
  echo "[provision] Creating database gis…"
  gcloud sql databases create gis --instance="$CLOUDSQL_INSTANCE" --project="$GCP_PROJECT"
else
  echo "[provision] Database gis already exists."
fi

echo "[provision] Setting postgres superuser password…"
gcloud sql users set-password postgres \
  --instance="$CLOUDSQL_INSTANCE" \
  --project="$GCP_PROJECT" \
  --password="$POSTGRES_ADMIN_PASSWORD"

if gcloud sql users list --instance="$CLOUDSQL_INSTANCE" --project="$GCP_PROJECT" --format="value(name)" | grep -qx "$MARTIN_USER"; then
  echo "[provision] User '$MARTIN_USER' exists — updating password…"
  gcloud sql users set-password "$MARTIN_USER" \
    --instance="$CLOUDSQL_INSTANCE" \
    --project="$GCP_PROJECT" \
    --password="$MARTIN_PASSWORD"
else
  echo "[provision] Creating user $MARTIN_USER…"
  gcloud sql users create "$MARTIN_USER" \
    --instance="$CLOUDSQL_INSTANCE" \
    --project="$GCP_PROJECT" \
    --password="$MARTIN_PASSWORD"
fi

CONN="${GCP_PROJECT}:${GCP_REGION}:${CLOUDSQL_INSTANCE}"
echo ""
echo "Done. Instance connection name (for Cloud SQL Auth Proxy / Cloud Run):"
echo "  $CONN"
echo ""
echo "Next: start Cloud SQL Auth Proxy, then run:"
echo "  ./deploy/scripts/apply_risk_schema_cloud_sql.sh"
echo ""
echo "DATABASE_URL for Martin / sync (Unix socket on Cloud Run, adjust for local proxy):"
echo "  postgres://${MARTIN_USER}:PASSWORD@/gis?host=/cloudsql/${CONN}"
