# Production deployment (GCP)

Step-by-step Cloud SQL + local Docker is in `BEGINNER_CLOUD_SQL_SWARMIFY.md`. This file covers **Secret Manager → Martin (Cloud Run) → Firestore sync (Cloud Run Job + Scheduler) → Flutter**.

## One-time config files

1. `deploy/gcp.env` — copy from `gcp.env.example` (non-secret: project, region, service names).
2. `deploy/cloudsql.env` — copy from `cloudsql.env.example` and set **`MARTIN_PASSWORD`** (and other DB fields). Used to build the socket `DATABASE_URL` for Secret Manager.

## Automated scripts (`deploy/scripts/`)

| Script | Purpose |
|--------|---------|
| `enable_apis.sh` | Cloud Run, Artifact Registry, Secret Manager, Cloud Scheduler, SQL Admin, IAM |
| `ensure_artifact_registry.sh` | Create Docker repo `risk-repo` (or skip if exists), `gcloud auth configure-docker` |
| `create_database_url_secret.sh` | Build `postgres://martin:…@/gis?host=/cloudsql/…` (password URL-encoded), create/update **`RISK_TILES_DATABASE_URL`** |
| `build_push_martin.sh` | `docker build -f Dockerfile.martin` + push `risk-martin:TAG` |
| `build_push_sync.sh` | `docker build -f deploy/Dockerfile.sync` + push `risk-tiles-sync:TAG` |
| `deploy_martin_cloud_run.sh` | Deploy **`risk-martin`**. Add **`--with-build`** to run **`ensure_artifact_registry`** + **`build_push_martin`** first (recommended one-liner). |
| `deploy_sync_job.sh` | Create/update **`risk-tiles-sync`** job. Add **`--with-build`** to build/push the sync image first. |
| `schedule_sync_job.sh` | Scheduler SA, **`roles/run.invoker`** on the job, HTTP POST to Run API every `SYNC_SCHEDULER_CRON` (default `0 */6 * * *`) |
| `run_full_gcp_setup.sh` | Runs the above in order (needs Docker + real `MARTIN_PASSWORD`) |
| `logs_tail_martin.sh` | Sample `gcloud logging read` for the Martin service |

### Checklist (order matters)

**Docker must be running** (Docker Desktop, Colima, Rancher Desktop, etc.). **`build_push_*.sh`** uses **`docker buildx build --platform linux/amd64 --push`** so images work on Cloud Run from **Apple Silicon** (plain `docker build` can produce a manifest index Cloud Run rejects).

Cloud Run only runs images that already exist in Artifact Registry — either run **`build_push_*.sh`** before **`deploy_*`**, or use **`--with-build`** on the deploy scripts so they build and push for you.

**Optional:** `SKIP_ARTIFACT_IMAGE_CHECK=1` skips the “image must exist” guard (only if you are sure the image is there).

1. `cp deploy/gcp.env.example deploy/gcp.env` (once) and edit if needed.
2. `deploy/cloudsql.env` with real **`MARTIN_PASSWORD`** (once).
3. `./deploy/scripts/enable_apis.sh` (once per project).
4. `./deploy/scripts/ensure_artifact_registry.sh` (once; configures `docker` auth for Artifact Registry).
5. `./deploy/scripts/create_database_url_secret.sh` (creates **`RISK_TILES_DATABASE_URL`**).
6. **Martin:** `./deploy/scripts/deploy_martin_cloud_run.sh --with-build`  
   (or: `build_push_martin.sh` then `deploy_martin_cloud_run.sh` without flags).
7. Browser: **`https://…/catalog`** → copy **`risk_tiles`** URL template.
8. **Sync job:** `./deploy/scripts/deploy_sync_job.sh --with-build`  
   (or: `build_push_sync.sh` then `deploy_sync_job.sh`).
9. `gcloud run jobs execute risk-tiles-sync --region=us-central1 --project=swarmify-16a5a --wait`
10. `./deploy/scripts/schedule_sync_job.sh`

**Copy-paste block (uses `--with-build` so push always happens before deploy):**

```bash
cd risk_tiles_backend
# gcp.env + cloudsql.env must exist (see steps 1–2 above). Start Docker.

./deploy/scripts/enable_apis.sh
./deploy/scripts/ensure_artifact_registry.sh
./deploy/scripts/create_database_url_secret.sh

./deploy/scripts/deploy_martin_cloud_run.sh --with-build
# Smoke test: open SERVICE_URL/catalog, copy risk_tiles tile template

./deploy/scripts/deploy_sync_job.sh --with-build
gcloud run jobs execute risk-tiles-sync --region=us-central1 --project=swarmify-16a5a --wait

./deploy/scripts/schedule_sync_job.sh
```

### Connection string (Secret Manager)

Unix socket pattern for Cloud Run in the same project as Cloud SQL:

`postgres://martin:PASSWORD@/gis?host=/cloudsql/swarmify-16a5a:us-central1:field-friend-risk&sslmode=disable`

Append **`&sslmode=disable`** (included by `create_database_url_secret.sh`). Without it, Martin’s libpq client may still use **`ssl_mode=Prefer`** on the socket and fail with **`TLS handshake: invalid dns name`**.

`create_database_url_secret.sh` URL-encodes the password. Same secret backs Martin and the sync job. Martin’s deploy also sets **`PGSSLMODE=disable`** as a fallback.

### Martin (tile server)

- Image: `us-central1-docker.pkg.dev/swarmify-16a5a/risk-repo/risk-martin:v1` (override tag in `gcp.env`).
- **`martin/config.yaml`** uses `sslmode: disable` — correct for the Unix socket from Cloud Run.
- **Memory / CPU:** The deploy script uses **`--memory=1Gi`** and **`--cpu-boost`**, and leaves **CPU throttling ON** (the gcloud default). `--cpu-boost` gives full CPU during startup so Martin + Postgres init can bind to PORT in time — that, not disabling throttling, is what protects cold-start reliability. Throttling ON keeps Cloud Run on **request-based billing** (CPU billed only while serving a tile). Do **not** add `--no-cpu-throttling`: it switches to instance-based billing and charges a full vCPU during idle keepalive windows, which caused a large bill spike under real traffic with no latency benefit. A longer **TCP startup probe** is also set so Cloud SQL + Martin have time to become ready.
- **OOM:** Martin with several workers + a large tile cache on **`512Mi`** often gets **OOM-killed** before it opens the HTTP port (same error message). The config uses **`worker_processes: 1`**, a smaller **`cache_size_mb`**, and **`postgres.auto_bounds: skip`** to reduce startup work.
- After deploy, **`https://…/catalog`** lists the `risk_tiles` layer URL template for **`RISK_TILES_PRODUCTION_URL`**.
- If startup still fails, open **Logging** for the revision and look for **PostgreSQL connection errors** or **`on_invalid` / missing `risk_tiles` table** (Martin aborts startup when sources are invalid).

#### Tiles return HTTP 500 / `mvt_agg_transfn: Could not find column 'id' of integer type`

The AcreScope map will show **markers** (GeoJSON circles) but **no coloured risk overlay**, because MapLibre receives no valid MVT payload.

**Cause:** PostGIS `ST_AsMVT` / `mvt_agg` reserves the column name **`id`** for the **numeric** MVT feature identifier. This project’s Firestore document id lives in a **`TEXT`** column — naming it `id` triggers this error. Rename to **`doc_id`** (`sql/004_rename_id_to_doc_id.sql`) and publish **`doc_id`** in Martin `properties` (not `id`).

**Fix:**

1. Apply **`sql/004_rename_id_to_doc_id.sql`** on your Postgres (Cloud SQL proxy / psql).
2. Redeploy Martin with **`--with-build`** so the image includes **`martin/config.yaml`** with `doc_id` properties.
3. Run **`sync.js`** (or the Cloud Run sync job) so new upserts target **`doc_id`** — use the updated **`sync/sync.js`** in this repo.

**Smoke test** (should **not** print `Unable to get tile` / `db error`):

```bash
curl -sS "https://YOUR-MARTIN-HOST/risk_tiles/1/0/0?v=1" | head -c 120
```

A healthy response is **binary** MVT or an empty tile — not HTTP 500.

### Sync job

- **Command:** `node sync.js` (see `deploy/Dockerfile.sync`).
- **Env:** `DATABASE_URL` (secret), `FIRESTORE_COLLECTION=riskTiles`, `GCLOUD_PROJECT=swarmify-16a5a`.
- **Auth:** Job runs as **`risk-tiles-sync-job@…`** with **Datastore Viewer** (Firestore read) + **Cloud SQL Client** + secret accessor. No JSON key in the image.

### Networking (VPC)

If Cloud SQL is **public IP** only, Cloud Run usually works with **`--add-cloudsql-instances`** / **`--set-cloudsql-instances`** and no VPC connector. If you move to **private IP only**, add a **VPC connector** and follow Cloud Run + Cloud SQL private IP docs.

### Flutter production builds

From `field_friend/`:

```bash
flutter build ipa \
  --dart-define=RISK_TILES_PRODUCTION_URL='https://YOUR-HOST/.../risk_tiles/{z}/{x}/{y}' \
  --dart-define=RISK_TILES_CACHE_VERSION=2026-04-14
```

Same `--dart-define` flags for `flutter build appbundle`. Bump **`RISK_TILES_CACHE_VERSION`** when tile data changes so clients skip stale caches.

### Operations and monitoring

- **Martin:** Cloud Run metrics (errors, latency, cold starts); logs: filter by service `risk-martin`.
- **Sync:** Alert on failed **Cloud Run Job** executions and **Cloud Scheduler** job failures.
- **Logs:** `gcloud logging read` with `resource.labels.service_name=risk-martin` or job name filters.

### AcreScope app (store binaries)

- **Martin base URL (prod):** `https://risk-martin-bjj6exybwa-uc.a.run.app` — catalog: `/catalog`, tile template: `/risk_tiles/{z}/{x}/{y}`.
- In **`field_friend/`**, run **`./scripts/build_production_risk_tiles.sh`** (`ipa` / `appbundle` / `apk`) to embed the production tile URL and cache version; mirror the same `--dart-define` flags in Xcode / Play Console CI.

## iOS / Android cleartext (dev only)

Production uses **HTTPS**. HTTP to localhost in debug still needs ATS / cleartext settings as in the main `README.md`.
