# Beginner guide: Cloud SQL for risk tiles (project `swarmify-16a5a`)

This walks you through creating a **Google Cloud SQL** database for the AcreScope **risk map** tiles. Your Firebase app already uses project **`swarmify-16a5a`** — we use the **same** Google Cloud project so billing and permissions stay in one place.

---

## What you are actually doing (plain English)

1. **Turn on** Google’s “Cloud SQL” service for your project (one switch).
2. **Create a managed PostgreSQL server** in the cloud (Google runs the server; you don’t install Linux).
3. **Create a database** named `gis` and a user **`martin`** that Martin/sync will use.
4. **Run a few SQL files** that create the `risk_tiles` table and PostGIS (maps need geometry).

You will type commands in **Terminal** on your Mac. You’ll need a **Google account** with access to the GCP project **`swarmify-16a5a`** and **billing enabled** (Cloud SQL is not free long-term; there is usually a free trial / credits for new accounts).

---

## Before you start: install these tools

| Tool | What it is | Install |
|------|------------|---------|
| **Google Cloud SDK** (`gcloud`) | Talks to your Google Cloud project from Terminal | [Install Cloud SDK](https://cloud.google.com/sdk/docs/install) |
| **Cloud SQL Auth Proxy** | Opens a **safe tunnel** from your laptop to the database (required for `psql`) | [Install the proxy](https://cloud.google.com/sql/docs/postgres/connect-auth-proxy) — put `cloud-sql-proxy` on your PATH |
| **psql** | PostgreSQL command-line client | [PostgreSQL app](https://postgresapp.com/) or `brew install libpq` then `brew link --force libpq` |

Check in Terminal:

```bash
gcloud --version
cloud-sql-proxy --version
psql --version
```

---

## Step 1 — Log in to Google Cloud and select your project

```bash
gcloud auth login
```

Sign in with the Google account that owns **`swarmify-16a5a`**.

Set the project **every time** you open a new Terminal (or add this to your shell profile):

```bash
gcloud config set project swarmify-16a5a
```

Check:

```bash
gcloud config get-value project
```

You should see: `swarmify-16a5a`.

---

## Step 2 — Turn on the Cloud SQL API (once per project)

```bash
gcloud services enable sqladmin.googleapis.com --project=swarmify-16a5a
```

Wait until it finishes (usually under a minute).

---

## Step 3 — Create your local env file (passwords stay on your machine)

1. Open the folder **`risk_tiles_backend`** in Finder (or `cd` there in Terminal).
2. Copy the example env file:

   ```bash
   cd /path/to/Field_Friend_app/risk_tiles_backend
   cp deploy/cloudsql.env.example deploy/cloudsql.env
   ```

3. Open **`deploy/cloudsql.env`** in a text editor.

4. Set these lines (keep quotes). **Use strong random passwords** for the two password lines — save them in a password manager.

```bash
export GCP_PROJECT="swarmify-16a5a"
export GCP_REGION="us-central1"

# Name for your Cloud SQL instance (letters, numbers, hyphens only)
export CLOUDSQL_INSTANCE="field-friend-risk"

# Small/cheap tier for learning; you can increase later in Google Console
export CLOUDSQL_TIER="db-f1-micro"

export MARTIN_USER="martin"
export MARTIN_PASSWORD="PASTE_A_LONG_RANDOM_PASSWORD_HERE"

export POSTGRES_ADMIN_PASSWORD="PASTE_A_DIFFERENT_LONG_RANDOM_PASSWORD_HERE"
```

**Notes:**

- **`GCP_REGION`**: `us-central1` is fine. If you prefer another region (e.g. Europe), change it — the instance will be created there.
- **`CLOUDSQL_INSTANCE`**: If `field-friend-risk` is already taken in your project, pick another name, e.g. `field-friend-risk-2`.
- Do **not** commit `deploy/cloudsql.env` to git (it is listed in `.gitignore`).

---

## Step 4 — Create the Cloud SQL instance, database, and users

Still inside **`risk_tiles_backend`**:

```bash
set -a
source deploy/cloudsql.env
set +a

chmod +x deploy/scripts/provision_cloud_sql.sh
./deploy/scripts/provision_cloud_sql.sh
```

**What this does:** Creates a PostgreSQL 15 instance (if it doesn’t exist), creates database **`gis`**, creates user **`martin`**, and sets the **`postgres`** superuser password to `POSTGRES_ADMIN_PASSWORD`.

**First run can take 10–20 minutes.** If something fails, read the red error text — common issues: billing not enabled, API not enabled, or instance name already used.

---

## Step 5 — Start the Cloud SQL Auth Proxy (leave this running)

Open a **second** Terminal tab/window. Run:

```bash
gcloud config set project swarmify-16a5a

cloud-sql-proxy --port 5432 "swarmify-16a5a:us-central1:field-friend-risk"
```

**Important:** If you changed `GCP_REGION` or `CLOUDSQL_INSTANCE` in `cloudsql.env`, replace `us-central1` and `field-friend-risk` in that line to match.

Leave this window open. You should see logs like “ready for new connections”.

---

## Step 6 — Apply the SQL schema (PostGIS + `risk_tiles` table)

Go back to your **first** Terminal (still in `risk_tiles_backend`):

```bash
set -a
source deploy/cloudsql.env
set +a

chmod +x deploy/scripts/apply_risk_schema_cloud_sql.sh
./deploy/scripts/apply_risk_schema_cloud_sql.sh
```

**What this does:** Connects through the proxy on port **5432** and runs:

- `sql/000_grant_connect.sql`
- `sql/001_schema.sql`
- `sql/002_grant_martin.sql`

If it prints **Done** without errors, your database is ready for Martin and the Firestore sync.

---

## Step 7 — Verify in Google Cloud Console (optional)

1. Open [Google Cloud Console](https://console.cloud.google.com/) and select project **swarmify-16a5a**.
2. Go to **SQL** → you should see instance **`field-friend-risk`** (or whatever you named it).
3. Status should be **Running**.

---

## Your connection string (for later: Martin on Cloud Run, sync job)

Cloud Run and sync typically use the **Unix socket** form:

```text
postgres://martin:YOUR_MARTIN_PASSWORD@/gis?host=/cloudsql/swarmify-16a5a:us-central1:field-friend-risk
```

Replace `YOUR_MARTIN_PASSWORD` with `MARTIN_PASSWORD` from your `deploy/cloudsql.env`. Store this in **Secret Manager** in production, not in source code.

---

## Common problems

| Problem | What to try |
|--------|-------------|
| `Permission denied` on scripts | Run `chmod +x deploy/scripts/*.sh` |
| `connection refused` on `psql` | Is **Cloud SQL Auth Proxy** still running in the other terminal? Same region/instance name? |
| `db-f1-micro` not available | Edit `CLOUDSQL_TIER` in `cloudsql.env` to `db-g1-small` or `db-custom-1-3840` and create a **new** instance name (or delete the failed one in Console). |
| Wrong project | Run `gcloud config set project swarmify-16a5a` again. |

---

## What’s next?

- Deploy **Martin** (tile server) to **Cloud Run** using `Dockerfile.martin` and point it at this database — see **`deploy/README.md`**.
- Run **Firestore → Postgres sync** on a schedule so `risk_tiles` has data.

---

## Quick reference — all commands in order

```bash
# One-time: tools + login
gcloud auth login
gcloud config set project swarmify-16a5a
gcloud services enable sqladmin.googleapis.com --project=swarmify-16a5a

# Env file (edit passwords!)
cd .../risk_tiles_backend
cp deploy/cloudsql.env.example deploy/cloudsql.env

# Provision
set -a && source deploy/cloudsql.env && set +a
./deploy/scripts/provision_cloud_sql.sh

# Terminal 2 — proxy (keep open)
cloud-sql-proxy --port 5432 "swarmify-16a5a:us-central1:field-friend-risk"

# Terminal 1 — schema
set -a && source deploy/cloudsql.env && set +a
./deploy/scripts/apply_risk_schema_cloud_sql.sh
```

Replace `field-friend-risk` and `us-central1` if you changed them in `cloudsql.env`.
