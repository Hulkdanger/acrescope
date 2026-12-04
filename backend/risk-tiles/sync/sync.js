#!/usr/bin/env node
/**
 * Firestore `riskTiles` → PostGIS `risk_tiles` sync.
 *
 * Modes:
 *   - Incremental (default): only reads documents whose `updatedAt` is newer
 *     than the stored watermark in `sync_state`. Dramatically cheaper than a
 *     full scan once the table is warm.
 *   - Full (SYNC_MODE=full, or if no watermark exists yet): walks the entire
 *     collection in document-id order.
 *
 * After the upsert phase, refreshes the `risk_tiles_low_zoom` aggregate so
 * overview tiles stay in sync.
 *
 * Env:
 *   DATABASE_URL     — postgres://user:pass@host:5432/gis
 *   GOOGLE_APPLICATION_CREDENTIALS — service account JSON (or ADC)
 *   GCLOUD_PROJECT   — optional; inferred from credentials if omitted
 *   FIRESTORE_COLLECTION — default riskTiles
 *   SYNC_MODE        — 'full' to force a complete rescan
 *   UPDATED_AT_FIELD — default 'updatedAt'; override if your docs use a
 *                      different field name
 *
 * Usage: npm install && npm run sync
 */

const path = require("path");
require("dotenv").config({ path: path.join(__dirname, "..", ".env") });
require("dotenv").config({ path: path.join(__dirname, ".env") });

const admin = require("firebase-admin");
const { Client } = require("pg");

const HALF_STEP = 0.25;
const BATCH_SIZE = 500;
const COLLECTION = process.env.FIRESTORE_COLLECTION || "riskTiles";
const DATABASE_URL = process.env.DATABASE_URL;
const SYNC_MODE = (process.env.SYNC_MODE || "auto").toLowerCase(); // 'full' | 'auto'
const UPDATED_AT_FIELD = process.env.UPDATED_AT_FIELD || "updatedAt";

if (!DATABASE_URL) {
  console.error("DATABASE_URL is required");
  process.exit(1);
}

if (!admin.apps.length) {
  admin.initializeApp();
}

function docToParams(id, data) {
  const lat = Number(data.lat);
  const lng = Number(data.lng);
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) {
    return null;
  }
  const risk = Number(data.risk_score);
  const risk_score = Number.isFinite(risk) ? risk : 0;
  const grid_date = data.grid_date != null ? String(data.grid_date) : "";
  const features = data.features != null ? data.features : {};
  const minLng = lng - HALF_STEP;
  const minLat = lat - HALF_STEP;
  const maxLng = lng + HALF_STEP;
  const maxLat = lat + HALF_STEP;

  return [
    id,
    lat,
    lng,
    risk_score,
    grid_date,
    JSON.stringify(features),
    minLng,
    minLat,
    maxLng,
    maxLat,
  ];
}

async function upsertBatch(client, rows) {
  if (!rows.length) return;
  const chunks = [];
  const params = [];
  let p = 1;
  for (const r of rows) {
    chunks.push(
      `($${p++},$${p++},$${p++},$${p++},$${p++},$${p++}::jsonb,ST_MakeEnvelope($${p++},$${p++},$${p++},$${p++},4326),NOW())`
    );
    params.push(
      r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9]
    );
  }
  const sql = `
INSERT INTO risk_tiles (doc_id, lat, lng, risk_score, grid_date, features, geom, synced_at)
VALUES ${chunks.join(",")}
ON CONFLICT (doc_id) DO UPDATE SET
  lat = EXCLUDED.lat,
  lng = EXCLUDED.lng,
  risk_score = EXCLUDED.risk_score,
  grid_date = EXCLUDED.grid_date,
  features = EXCLUDED.features,
  geom = EXCLUDED.geom,
  synced_at = EXCLUDED.synced_at`;
  await client.query(sql, params);
}

async function readWatermark(client) {
  try {
    const res = await client.query(
      "SELECT last_updated_at FROM sync_state WHERE collection = $1",
      [COLLECTION]
    );
    if (res.rows.length === 0) return null;
    return res.rows[0].last_updated_at;
  } catch (e) {
    // Table may not exist yet (first run before migration). Fall back to full.
    if (/relation .* does not exist/i.test(String(e))) return null;
    throw e;
  }
}

async function writeWatermark(client, lastUpdatedAt, lastDocId) {
  await client.query(
    `INSERT INTO sync_state (collection, last_updated_at, last_doc_id, last_run_at)
     VALUES ($1, $2, $3, NOW())
     ON CONFLICT (collection) DO UPDATE SET
       last_updated_at = EXCLUDED.last_updated_at,
       last_doc_id     = EXCLUDED.last_doc_id,
       last_run_at     = NOW()`,
    [COLLECTION, lastUpdatedAt, lastDocId]
  );
}

async function refreshLowZoom(client) {
  try {
    const started = Date.now();
    await client.query("SELECT refresh_risk_tiles_low_zoom()");
    console.log(
      `Low-zoom aggregate refreshed in ${(Date.now() - started) / 1000}s`
    );
  } catch (e) {
    // Optional: if 003_indexes_and_aggregates.sql hasn't been applied, skip.
    if (/does not exist/i.test(String(e))) {
      console.warn(
        "refresh_risk_tiles_low_zoom() missing; run 003_indexes_and_aggregates.sql to enable low-zoom tiles"
      );
      return;
    }
    throw e;
  }
}

async function syncIncremental(db, client, watermark) {
  const col = db.collection(COLLECTION);
  let q = col
    .where(UPDATED_AT_FIELD, ">", watermark)
    .orderBy(UPDATED_AT_FIELD, "asc")
    .limit(BATCH_SIZE);

  let total = 0;
  let skipped = 0;
  let lastUpdatedAt = watermark;
  let lastDocId = null;
  let cursor = null;

  for (;;) {
    const query = cursor ? q.startAfter(cursor) : q;
    const snap = await query.get();
    if (snap.empty) break;

    const batch = [];
    for (const doc of snap.docs) {
      const data = doc.data();
      const params = docToParams(doc.id, data);
      if (params) batch.push(params);
      else skipped++;

      const u = data[UPDATED_AT_FIELD];
      if (u && typeof u.toDate === "function") {
        const d = u.toDate();
        if (!lastUpdatedAt || d > lastUpdatedAt) lastUpdatedAt = d;
      }
      lastDocId = doc.id;
    }

    if (batch.length) {
      await upsertBatch(client, batch);
      total += batch.length;
      process.stdout.write(`\rIncremental synced ${total} (skipped ${skipped})`);
    }

    cursor = snap.docs[snap.docs.length - 1];
    if (snap.size < BATCH_SIZE) break;
  }

  return { total, skipped, lastUpdatedAt, lastDocId };
}

async function syncFull(db, client) {
  const col = db.collection(COLLECTION);
  let lastDoc = null;
  let total = 0;
  let skipped = 0;
  let maxUpdatedAt = null;
  let lastDocId = null;

  for (;;) {
    let q = col.orderBy(admin.firestore.FieldPath.documentId()).limit(BATCH_SIZE);
    if (lastDoc) q = q.startAfter(lastDoc);
    const snap = await q.get();
    if (snap.empty) break;

    const batch = [];
    for (const doc of snap.docs) {
      const data = doc.data();
      const params = docToParams(doc.id, data);
      if (params) batch.push(params);
      else skipped++;

      const u = data[UPDATED_AT_FIELD];
      if (u && typeof u.toDate === "function") {
        const d = u.toDate();
        if (!maxUpdatedAt || d > maxUpdatedAt) maxUpdatedAt = d;
      }
      lastDocId = doc.id;
    }

    if (batch.length) {
      await upsertBatch(client, batch);
      total += batch.length;
      process.stdout.write(`\rFull synced ${total} (skipped ${skipped})`);
    }

    lastDoc = snap.docs[snap.docs.length - 1];
    if (snap.size < BATCH_SIZE) break;
  }

  return { total, skipped, lastUpdatedAt: maxUpdatedAt, lastDocId };
}

async function main() {
  const db = admin.firestore();
  const client = new Client({ connectionString: DATABASE_URL });

  await client.connect();
  console.log("Connected to Postgres");

  const watermark = SYNC_MODE === "full" ? null : await readWatermark(client);

  let result;
  if (watermark) {
    console.log(
      `Incremental sync: pulling docs with ${UPDATED_AT_FIELD} > ${watermark.toISOString()}`
    );
    try {
      result = await syncIncremental(db, client, watermark);
    } catch (e) {
      // Most likely cause: missing composite index on `updatedAt`. Surface a
      // clear hint so the operator knows what to create, then fall through to
      // a full resync so data is never stale.
      console.warn(
        `\nIncremental query failed (${e.message || e}); falling back to full sync. ` +
          `If this repeats, create a Firestore index on (${UPDATED_AT_FIELD} ASC).`
      );
      result = await syncFull(db, client);
    }
  } else {
    console.log("Full sync (no watermark)");
    result = await syncFull(db, client);
  }

  if (result.lastUpdatedAt) {
    await writeWatermark(client, result.lastUpdatedAt, result.lastDocId);
  }

  await refreshLowZoom(client);

  console.log(
    `\nDone. Upserted ${result.total}, skipped invalid lat/lng: ${result.skipped}. ` +
      `Watermark: ${result.lastUpdatedAt ? result.lastUpdatedAt.toISOString() : "n/a"}`
  );
  await client.end();
  process.exit(0);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
