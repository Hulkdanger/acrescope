# Risk tiles backend (PostGIS + Martin)

Vector tiles (MVT) for the AcreScope risk map. Geometry matches the app: each Firestore `riskTiles` document becomes a **0.25° square** around its `lat` / `lng` (same as `firestore_map.dart`).

## What is here

| Piece | Role |
|--------|------|
| `docker-compose.yml` | Local **PostGIS** + **Martin** tile server |
| `sql/001_schema.sql` | Table `risk_tiles` + GIST index |
| `martin/config.yaml` | Publishes MVT layer `risk_tiles` with properties `doc_id`, `risk_score`, `grid_date` |
| `sync/` | Node script: **Firestore → Postgres** full upsert |
| `Dockerfile.martin` | Run Martin on Cloud Run / a VM against managed Postgres |

## Prerequisites

- **Docker** (for local stack)
- **Node.js 18+** (for sync)
- A **Google Cloud service account** JSON with Firestore read access (`roles/datastore.user` or a custom role that can read `riskTiles`)

## Local setup

1. Copy env and edit credentials:

   ```bash
   cp .env.example .env
   # Set GOOGLE_APPLICATION_CREDENTIALS to your JSON path (or use gcloud auth application-default login)
   ```

2. Start PostGIS and Martin:

   ```bash
   docker compose up -d
   ```

   First run creates a Docker volume and applies `sql/001_schema.sql`. If you change the SQL later, reset the DB:

   ```bash
   docker compose down -v && docker compose up -d
   ```

3. Install sync dependencies and run a full sync:

   ```bash
   cd sync && npm install && cd ..
   DATABASE_URL=postgres://postgres:postgres@127.0.0.1:5432/gis npm run sync --prefix sync
   ```

   Or from `sync/`: `npm run sync` with `DATABASE_URL` in `../.env`.

4. Confirm tiles:

   - Catalog: [http://localhost:3000/catalog](http://localhost:3000/catalog)
   - Martin usually exposes table tiles at a path like `/risk_tiles/{z}/{x}/{y}` — **use the exact URLs from `/catalog`** (they include the correct template for your Martin version).

### MapLibre style snippet

Use the `tiles` URL from `/catalog` as the `tiles` array in a vector source, and add a `fill` layer with `source-layer` set to the layer id from TileJSON (this project uses **`risk_tiles`** in `martin/config.yaml`).

## Production (outline)

1. **Cloud SQL for PostgreSQL** with PostGIS enabled (create the same table + index; run `001_schema.sql` once).
2. **Networking**: Martin (or Cloud Run with `Dockerfile.martin`) must reach Cloud SQL on the private network or via **Cloud SQL Auth Proxy**.
3. **Sync job**: Run `sync/sync.js` on a schedule (Cloud Scheduler → Cloud Run job / Cloud Functions with VPC connector) or after pipelines that update Firestore.
4. **Secrets**: Store `DATABASE_URL` and service account JSON in **Secret Manager**; inject at runtime.
5. **TLS & auth**: Put **HTTPS** in front of Martin; if tiles are not public, terminate auth at an **API gateway** or **Cloud Run** (IAM / Firebase App Check proxy) and keep Postgres off the public internet.

## Environment variables

| Variable | Description |
|----------|-------------|
| `DATABASE_URL` | Postgres connection string (include `?sslmode=require` for Cloud SQL if needed) |
| `GOOGLE_APPLICATION_CREDENTIALS` | Path to service account JSON |
| `GCLOUD_PROJECT` | Optional if not in credentials |
| `FIRESTORE_COLLECTION` | Default `riskTiles` |

## Firestore document shape (expected)

Aligned with `firestore_map.dart`: `lat`, `lng`, `risk_score`, `grid_date`, `features` (object stored as JSONB). Documents missing valid `lat`/`lng` are skipped.

## Troubleshooting

- **Martin will not start**: Check logs with `docker compose logs martin`. If the config format changed between Martin versions, compare your image tag with [Martin configuration docs](https://maplibre.org/martin/config-file/).
- **Empty tiles**: Run sync; verify row count with `psql` and `SELECT COUNT(*) FROM risk_tiles;`.
- **Docker image tag**: If `v0.15.0` is unavailable, set `image: ghcr.io/maplibre/martin:latest` in `docker-compose.yml`.

## Flutter app: vector tiles + cache version

See `field_friend/lib/custom_code/widgets/risk_vector_map_config.dart`.

- **`RISK_TILES_URL`** — optional; when set, MapLibre + MVT tiles are used in **all** build modes (local Martin, staging, etc.).
- **`RISK_TILES_PRODUCTION_URL`** — when `RISK_TILES_URL` is empty, **release and profile** builds use this HTTPS URL (App Store / Play). Debug builds ignore it so default dev runs stay on Google Maps + Firestore unless you set `RISK_TILES_URL`.

After `docker compose up` and sync, confirm the tile template from [http://localhost:3000/catalog](http://localhost:3000/catalog).

**Local dev** (iOS Simulator / Mac host): pass Martin’s URL explicitly, for example:

```bash
cd field_friend
flutter run \
  --dart-define=RISK_TILES_URL=http://127.0.0.1:3000/risk_tiles/{z}/{x}/{y} \
  --dart-define=RISK_TILES_CACHE_VERSION=1
```

For **Android emulator** use the host loopback alias:

```bash
cd field_friend
flutter run \
  --dart-define=RISK_TILES_URL=http://10.0.2.2:3000/risk_tiles/{z}/{x}/{y} \
  --dart-define=RISK_TILES_CACHE_VERSION=1
```

**Physical iPhone/Android device (USB or Wi‑Fi debug):** `127.0.0.1` is the phone itself, not your Mac. Use your computer’s **LAN IP** (same network as the phone), for example:

```bash
flutter run \
  --dart-define=RISK_TILES_URL='http://192.168.1.42:3000/risk_tiles/{z}/{x}/{y}'
```

(Replace `192.168.1.42` with your machine’s address: macOS *System Settings → Network*, or `ipconfig getifaddr en0`.) Ensure **Docker** is running Martin with `3000:3000` and macOS **Firewall** allows incoming connections on port 3000 for `com.docker.backend` or your terminal if prompted.

Bump **`RISK_TILES_CACHE_VERSION`** whenever you publish new tiles so clients skip stale CDN/browser caches.

### Store / CI release builds

Use your **HTTPS** Martin URL from production (path must match `/catalog`, usually `…/risk_tiles/{z}/{x}/{y}`):

```bash
cd field_friend
flutter build ipa \
  --dart-define=RISK_TILES_PRODUCTION_URL=https://tiles.yourdomain.com/risk_tiles/{z}/{x}/{y} \
  --dart-define=RISK_TILES_CACHE_VERSION=2026-04-14
```

Same `--dart-define` flags for `flutter build apk` / `appbundle`. In **Xcode**, add the defines under *Runner → Build Settings → User-Defined* or pass via your CI (Codemagic, Fastlane, etc.); see [Flutter compile-time variables](https://docs.flutter.dev/deployment/flavors#passing-dart-define-flags).

## Production deploy & scheduled sync

See **`deploy/README.md`** (Cloud SQL, Cloud Run for Martin, Cloud Run Job + Scheduler for sync, `Dockerfile.sync`).

## Performance add-ons

Three upgrades live alongside the base pipeline. They are strictly opt-in — the
original Martin/PostGIS setup keeps working without them — but turning them on
cuts the client's time-to-first-tile and bandwidth usage substantially.

### 1. Indexes + low-zoom aggregate (`sql/003_indexes_and_aggregates.sql`)

Apply once against the same database as the schema:

```bash
psql "$DATABASE_URL" -f sql/003_indexes_and_aggregates.sql
```

This adds:

- `risk_tiles_grid_date_idx` (btree on `grid_date`) and
  `risk_tiles_risk_score_hot_idx` (partial btree on `risk_score > 0`) to speed
  up Martin's filter expressions.
- `risk_tiles_low_zoom` — a pre-aggregated `~1° cell` table for z 0–4 overview
  tiles. At those zooms the client otherwise receives thousands of fine cells
  per tile, most of which collapse to a single pixel.
- `sync_state` — the watermark used by the incremental sync below.
- `refresh_risk_tiles_low_zoom()` — call after each sync to rebuild the
  aggregate. `sync.js` does this automatically.

### 2. Incremental sync (`sync/sync.js`)

The sync job now writes an `updatedAt` watermark to `sync_state` and, on the
next run, only pulls documents changed since then. The refresh of the low-zoom
aggregate is also wired into the same job.

- Default mode is `auto` — uses the watermark when present, falls back to full.
- Force a full rescan with `SYNC_MODE=full npm run sync` (useful after
  schema changes or when backfilling).
- Requires your Firestore documents to have an `updatedAt` timestamp. If they
  don't, either populate it at write time or set `UPDATED_AT_FIELD` to another
  monotonic field.

You'll likely need a Firestore index on the single-field `updatedAt` ordering
the first time you run incremental mode; Firestore will emit a one-click link
in the error output.

### 3. Pre-generated PMTiles (`scripts/export_pmtiles.sh`)

For the read-heavy public map, export a static `.pmtiles` file and serve it
from any object store + CDN. The Flutter client can then fetch range requests
directly from the CDN without touching Martin or PostGIS at all.

```bash
DATABASE_URL=postgres://... ./scripts/export_pmtiles.sh
gsutil -h "Cache-Control: public, max-age=3600, immutable" cp \
  pmtiles-out/risk_tiles.pmtiles gs://your-bucket/risk_tiles.pmtiles
```

Requires `ogr2ogr`, `tippecanoe`, and the `pmtiles` CLI to be on `$PATH`. Safe
to run on a schedule (e.g., nightly in a Cloud Run Job that triggers after the
sync completes).
