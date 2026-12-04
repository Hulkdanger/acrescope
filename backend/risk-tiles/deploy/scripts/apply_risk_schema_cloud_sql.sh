#!/usr/bin/env bash
# Apply sql/000_*.sql, 001_schema.sql, 002_grant_martin.sql via psql.
#
# Prerequisites:
#   Cloud SQL Auth Proxy running, e.g.:
#     cloud-sql-proxy --port 5432 "${GCP_PROJECT}:${GCP_REGION}:${CLOUDSQL_INSTANCE}" &
#   Or connect to Cloud SQL private IP with SSL if your network allows.
#
# Environment (source deploy/cloudsql.env):
#   GCP_PROJECT, GCP_REGION, CLOUDSQL_INSTANCE
#   POSTGRES_ADMIN_PASSWORD — password for user postgres (superuser)
#
# Usage:
#   cd risk_tiles_backend
#   set -a && source deploy/cloudsql.env && set +a
#   cloud-sql-proxy --port 5432 "${GCP_PROJECT}:${GCP_REGION}:${CLOUDSQL_INSTANCE}" &
#   ./deploy/scripts/apply_risk_schema_cloud_sql.sh

set -euo pipefail

: "${GCP_PROJECT:?}"
: "${GCP_REGION:?}"
: "${CLOUDSQL_INSTANCE:?}"
: "${MARTIN_USER:?}"
: "${POSTGRES_ADMIN_PASSWORD:?Set POSTGRES_ADMIN_PASSWORD for user postgres}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

export PGPASSWORD="$POSTGRES_ADMIN_PASSWORD"
PGHOST="${PGHOST:-127.0.0.1}"
PGPORT="${PGPORT:-5432}"

psql_cmd() {
  psql -v ON_ERROR_STOP=1 -h "$PGHOST" -p "$PGPORT" -U postgres "$@"
}

echo "[apply] GRANT CONNECT (maintenance DB postgres)…"
psql_cmd -d postgres -f "$ROOT_DIR/sql/000_grant_connect.sql"

echo "[apply] 001_schema.sql on gis…"
psql_cmd -d gis -f "$ROOT_DIR/sql/001_schema.sql"

echo "[apply] 002_grant_martin.sql on gis…"
psql_cmd -d gis -f "$ROOT_DIR/sql/002_grant_martin.sql"

echo "[apply] Done. risk_tiles table ready for Martin and Firestore sync."
