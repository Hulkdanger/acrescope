// Hardened FAO ArcGIS → Firestore ingest (Gen-2, Node 18, TypeScript)
// - HTTP fast-ACK publisher: ingestLocustRunNow
// - Pub/Sub worker: ingestLocustV2Worker
// - Pulls from VIEW layer; clamps since to last 30 days
// - Uses Obs_Date in where (no time= parameter)
// - OAuth2 client-credentials to ArcGIS; token per run

import { onRequest, onCall, HttpsError } from "firebase-functions/v2/https";
import { onMessagePublished } from "firebase-functions/v2/pubsub";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { onDocumentCreated, onDocumentUpdated } from "firebase-functions/v2/firestore";
import { defineSecret } from "firebase-functions/params";
import * as logger from "firebase-functions/logger";
import * as admin from "firebase-admin";
import { PubSub } from "@google-cloud/pubsub";

// Explicit credential + projectId so FCM (and other APIs) get a valid OAuth2 token in Cloud Run/Gen-2.
// Security: applicationDefault() uses the runtime service account (no keys in code); projectId is not secret.
const PROJECT_ID = process.env.GCLOUD_PROJECT || process.env.GCP_PROJECT || "swarmify-16a5a";
admin.initializeApp({
  credential: admin.credential.applicationDefault(),
  projectId: PROJECT_ID,
});

// ---------- Types ----------
type ArcGISFeature = {
  attributes: Record<string, unknown>;
  geometry?: { x?: number; y?: number } | null;
};

type ArcGISQueryResponse = {
  features?: ArcGISFeature[];
  error?: { code?: number; message?: string; details?: unknown[] };
};

// ---------- Config / Env ----------
const REGION = process.env.FUNCTION_REGION || "us-central1";

const COLLECTION = process.env.COLLECTION || "locustObservations";
const TOPIC = process.env.TOPIC || "ingest-locust-v2";

// Right-sizing defaults for function runtime options. Cold-start cost and
// per-invocation memory on v2 functions matter to end-user latency, so we
// make intent explicit instead of relying on Firebase defaults.
//
// Light callables (small payloads, fast Firestore writes) get 256MiB and a
// short 10s timeout. Ingest workers that fetch multiple pages of ArcGIS
// data need more memory and a longer ceiling. Cloud Scheduler and Pub/Sub
// handlers get the heavy tier.
const LIGHT_OPTS = { memory: "256MiB" as const, timeoutSeconds: 10, region: REGION };
const MEDIUM_OPTS = { memory: "512MiB" as const, timeoutSeconds: 60, region: REGION };
const HEAVY_OPTS = { memory: "1GiB" as const, timeoutSeconds: 540, region: REGION };

// Origin allowlist for HTTP endpoints. Default to denying browser CORS
// entirely (admin endpoints are intended for ops tooling / curl, not for
// in-browser calls). Set ALLOWED_ORIGINS to a comma-separated list to opt
// specific origins in.
const ALLOWED_ORIGINS = (process.env.ALLOWED_ORIGINS || "")
  .split(",")
  .map((s) => s.trim())
  .filter((s) => s.length > 0);
const HTTP_CORS: string[] | boolean = ALLOWED_ORIGINS.length > 0 ? ALLOWED_ORIGINS : false;

// Generic error body for HTTP endpoints — never leaks `String(e)` to the
// caller. The full error is still logged via firebase-functions/logger so
// operators can find it in Cloud Logging.
//
// Typed loosely as `any` because the v2 onRequest handler hands us an
// Express response and firebase-functions doesn't re-export the type. We
// only call `.status(n).json(...)` which exists on every flavour of it.
function logAndRespondError(
  res: { status(code: number): { json(body: unknown): void } },
  status: number,
  context: string,
  err: unknown
): void {
  logger.error(context, { error: String(err), stack: (err as Error)?.stack });
  res.status(status).json({ ok: false, error: "internal_error" });
}

// Admin/diagnostic HTTP endpoints are gated behind a shared secret so they
// can't be invoked by random internet traffic. Set `ADMIN_TOKEN` via Secret
// Manager / env, then call with `?token=…` or the `x-admin-token` header.
//
// Fail-closed: when the token is unset OR shorter than 32 chars, every admin
// HTTP endpoint returns 503 "admin endpoints disabled". The previous
// behaviour ("if unset, allow everyone") meant a misconfigured prod
// deployment exposed ingest/diagnostic surfaces to the public internet.
//
// Local emulator escape hatch: set FUNCTIONS_EMULATOR=true (the Firebase
// emulator does this automatically) to skip the gate entirely.
const ADMIN_TOKEN = process.env.ADMIN_TOKEN || "";
const IS_EMULATOR = process.env.FUNCTIONS_EMULATOR === "true";
const ADMIN_TOKEN_OK = ADMIN_TOKEN.length >= 32;

// App Check is enforced on callables in production. In the local emulator
// we disable it so developer machines without an attestation provider still
// work. Set ALLOW_UNATTESTED=1 to bypass in production for emergency repairs
// (logged loudly).
let allowUnattested = false;
if (process.env.ALLOW_UNATTESTED_UNTIL) {
  const until = new Date(process.env.ALLOW_UNATTESTED_UNTIL);
  if (!isNaN(until.getTime()) && until > new Date()) {
    allowUnattested = true;
    logger.warn(`[BOOT] App Check enforcement disabled until ${until.toISOString()}`);
  } else {
    logger.warn("[BOOT] ALLOW_UNATTESTED_UNTIL is expired or invalid, enforcing App Check");
  }
}
const ENFORCE_APP_CHECK = !IS_EMULATOR && !allowUnattested;

if (!ADMIN_TOKEN_OK && !IS_EMULATOR) {
  logger.warn("[BOOT] ADMIN_TOKEN missing or <32 chars; admin HTTP endpoints will refuse all requests");
}

function timingSafeEq(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let mismatch = 0;
  for (let i = 0; i < a.length; i++) {
    mismatch |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return mismatch === 0;
}

function isAdminAuthorized(req: import("firebase-functions/v2/https").Request): boolean {
  if (IS_EMULATOR) return true;
  if (!ADMIN_TOKEN_OK) return false; // fail closed
  const header = (req.headers["x-admin-token"] ?? "") as string;
  return timingSafeEq(header, ADMIN_TOKEN);
}

const SOURCE_URL =
  process.env.SOURCE_URL ||
  "https://services5.arcgis.com/sjP4Ugu5s0dZWLjd/arcgis/rest/services/Ramses_Observations_Dashboard_View/FeatureServer/0";

const ARCGIS_CLIENT_ID = process.env.ARCGIS_CLIENT_ID || "";
// Secret Manager — set via: firebase functions:secrets:set ARCGIS_CLIENT_SECRET
// Falls back to env var for local emulator / legacy deployments.
const ARCGIS_CLIENT_SECRET_SM = defineSecret("ARCGIS_CLIENT_SECRET");
const REFERER = process.env.REFERER;
// TTL disabled — documents are kept indefinitely so the mobile app's 90-day
// (and future) filter windows always have data available.
const TTL_DAYS: number | null = null;

const HAS_CLIENT_ID = !!ARCGIS_CLIENT_ID;
// HAS_CLIENT_SECRET is checked at call time since the secret is now loaded lazily.
const HAS_REFERER = !!REFERER;

const STATE_DOC_PATH = "ingestState/locustObservations";

// ---------- Boot log ----------
logger.info("[BOOT]", {
  REGION,
  COLLECTION,
  SOURCE_URL,
  FIELD: "Obs_Date",
  TOPIC,
  HAS_CLIENT_ID,
  HAS_REFERER,
});

// ---------- Helpers ----------
export function ensureQueryUrl(u: string): string {
  const url = new URL(u);
  if (!/\/(?:query)\/?$/.test(url.pathname)) {
    url.pathname = url.pathname.replace(/\/+$/, "") + "/query";
  }
  const f = url.searchParams.get("f");
  if (!f || f.toLowerCase() !== "json") {
    url.searchParams.set("f", "json");
  }
  return url.toString();
}

function two(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

function formatUTCToSQL(dt: Date): string {
  return `${dt.getUTCFullYear()}-${two(dt.getUTCMonth() + 1)}-${two(dt.getUTCDate())} ${two(dt.getUTCHours())}:${two(dt.getUTCMinutes())}:${two(dt.getUTCSeconds())}`;
}

export function clampSinceFor120d(since?: Date): string {
  const now = new Date();
  // Clamp to a safe lookback window (120 days) so catch-up ingests can
  // recover data missed during extended outages.
  const minSince = new Date(now.getTime() - 120 * 24 * 60 * 60 * 1000);
  let use = since ? new Date(since) : minSince;
  if (use.getTime() < minSince.getTime()) use = minSince;
  return formatUTCToSQL(use);
}

function buildWhere(sinceUTC: string): string {
  return `Obs_Date >= TIMESTAMP '${sinceUTC}'`;
}

async function getArcGISToken(): Promise<string> {
  // Prefer Secret Manager value; fall back to env var for emulator compat.
  const clientSecret = ARCGIS_CLIENT_SECRET_SM.value() || process.env.ARCGIS_CLIENT_SECRET || "";
  if (!ARCGIS_CLIENT_ID || !clientSecret) {
    throw new Error("ArcGIS client credentials missing (ARCGIS_CLIENT_ID/ARCGIS_CLIENT_SECRET)");
  }
  const form = new URLSearchParams();
  form.set("f", "json");
  form.set("grant_type", "client_credentials");
  form.set("client_id", ARCGIS_CLIENT_ID);
  form.set("client_secret", clientSecret);

  const resp = await (globalThis as any).fetch("https://www.arcgis.com/sharing/rest/oauth2/token", {
    method: "POST",
    headers: {
      "Content-Type": "application/x-www-form-urlencoded",
      Accept: "application/json",
    },
    body: form.toString(),
  });
  const text = await resp.text();
  if (!resp.ok) {
    throw new Error(`ArcGIS token fetch failed: ${resp.status} ${resp.statusText} body=${text.slice(0, 300)}`);
  }
  let json: any;
  try {
    json = JSON.parse(text);
  } catch (e) {
    throw new Error(`ArcGIS token parse failed: ${String(e)} body=${text.slice(0, 300)}`);
  }
  const token = json?.access_token as string | undefined;
  if (!token) throw new Error(`ArcGIS token missing access_token body=${text.slice(0, 300)}`);
  return token;
}

export function normLon(lon: number): number {
  if (lon > 180) return lon - 360;
  if (lon < -180) return lon + 360;
  return lon;
}

function parseArcGISTime(v: unknown): Date | undefined {
  if (v == null) return undefined;
  if (typeof v === "number" && Number.isFinite(v)) return new Date(v);
  if (typeof v === "string") {
    const d = new Date(v);
    if (!isNaN(d.getTime())) return d;
  }
  return undefined;
}

function getIdFromFeature(feat: ArcGISFeature): string | undefined {
  const a = feat.attributes || {};
  const gid = a["GlobalID"];
  if (typeof gid === "string" && gid.trim().length > 0) return gid.trim();
  const oid = a["OBJECTID"];
  if (typeof oid === "number") return String(oid);
  if (typeof oid === "string") return oid;
  return undefined;
}

function pickString(attrs: Record<string, unknown>, key: string): string | undefined {
  const v = attrs[key];
  return typeof v === "string" && v.length > 0 ? v : undefined;
}

async function fetchAllSince(
  baseUrl: string,
  sinceUTC: string,
  token: string
): Promise<{ features: ArcGISFeature[]; status: number; debugUrl: string }> {
  const normalized = ensureQueryUrl(baseUrl);
  const all: ArcGISFeature[] = [];

  const common = new URLSearchParams();
  common.set("where", buildWhere(sinceUTC));
  common.set("outFields", "*");
  common.set("orderByFields", "Obs_Date ASC, OBJECTID ASC");
  common.set("returnGeometry", "true");
  common.set("outSR", "4326");
  common.set("resultRecordCount", "2000");
  common.set("f", "json");

  // Debug URL without token
  const dbg = new URL(normalized);
  for (const [k] of dbg.searchParams.entries()) {
    if (k.toLowerCase() !== "f") dbg.searchParams.delete(k);
  }
  for (const [k, v] of common.entries()) dbg.searchParams.set(k, v);
  const debugUrl = dbg.toString();
  logger.info("Fetching", { url: debugUrl });

  let offset = 0;
  let page = 1;
  let firstStatus = 0;

  for (;;) {
    const url = new URL(normalized);
    for (const [k, v] of common.entries()) url.searchParams.set(k, v);
    url.searchParams.set("resultOffset", String(offset));
    url.searchParams.set("token", token);

    let resp: any;
    let text: string;
    try {
      resp = await (globalThis as any).fetch(url.toString(), {
        method: "GET",
        headers: {
          Accept: "application/json",
          ...(REFERER ? { Referer: REFERER } : {}),
        },
      });
      text = await resp.text();
    } catch (e) {
      throw new Error(`Fetch error: ${String(e)}`);
    }

    if (!firstStatus) firstStatus = resp.status || 0;
    if (!resp.ok) {
      throw new Error(`ArcGIS query failed: ${resp.status} ${resp.statusText} body=${text.slice(0, 300)}`);
    }

    let data: ArcGISQueryResponse;
    try {
      data = JSON.parse(text) as ArcGISQueryResponse;
    } catch (e) {
      throw new Error(`ArcGIS JSON parse failed: ${String(e)} body=${text.slice(0, 300)}`);
    }

    if (data.error) {
      const { code, message, details } = data.error;
      throw new Error(`ArcGIS error ${code ?? ""}: ${message} details=${JSON.stringify(details ?? []).slice(0, 200)}`);
    }

    const features = Array.isArray(data.features) ? data.features : [];
    logger.info("Page", { page, count: features.length, offset });
    all.push(...features);

    if (features.length < 2000) break;
    offset += features.length;
    page += 1;
  }

  logger.info("Fetch status and features.len", { status: firstStatus, features_len: all.length });
  return { features: all, status: firstStatus, debugUrl };
}

async function mapAndUpsert(features: ArcGISFeature[]): Promise<{ upserts: number; deletes: number; maxObs?: Date; maxObjectId?: number }> {
  const db = admin.firestore();
  const writer = db.bulkWriter();
  let upserts = 0;
  let deletes = 0;
  let maxObs: Date | undefined;
  let maxObjectId: number | undefined;

  for (const feat of features) {
    try {
      const attrs = feat.attributes || {};
      const id = getIdFromFeature(feat);
      if (!id) {
        logger.warn("Skipping feature with no id", { attrs });
        continue;
      }

      const x = typeof feat.geometry?.x === "number" ? feat.geometry!.x : undefined;
      const y = typeof feat.geometry?.y === "number" ? feat.geometry!.y : undefined;
      if (typeof x !== "number" || typeof y !== "number" || !Number.isFinite(x) || !Number.isFinite(y)) {
        logger.warn("Skipping feature with invalid geometry", { id, x, y });
        continue;
      }
      const lon = normLon(x);
      const lat = y;
      const location = new admin.firestore.GeoPoint(lat, lon);

      // Prefer Obs_Date, but fall back to common aliases if missing
      let obsDate = parseArcGISTime((attrs as any)["Obs_Date"]);
      if (!obsDate) {
        const candidates = [
          "OBS_DATE",
          "ObsDate",
          "ObservationDate",
          "observationDate",
          "obs_date",
          "report_date",
          "date",
          "Date",
          "last_edited_date",
        ];
        for (const key of candidates) {
          const d = parseArcGISTime((attrs as any)[key]);
          if (d) { obsDate = d; break; }
        }
      }
      if (!obsDate) {
        logger.warn("Skipping feature with invalid date field", { id });
        continue;
      }

      if (!maxObs || obsDate.getTime() > maxObs.getTime()) maxObs = obsDate;
      const oidVal = attrs["OBJECTID"];
      if (typeof oidVal === "number") {
        if (maxObjectId == null || oidVal > maxObjectId) maxObjectId = oidVal;
      }

      const doc: Record<string, unknown> = {
        location,
        obsDate: admin.firestore.Timestamp.fromDate(obsDate),
      };

      // TTL disabled — no expireAt field written.

      const keys = ["Behaviour", "Maturity", "Country", "RAMSES_Locust_Type", "Breeding", "Report_ID"];
      const a = attrs as Record<string, unknown>;
      for (const k of keys) {
        const v = pickString(a, k);
        if (v !== undefined) doc[k] = v;
      }

      const ref = admin.firestore().collection(COLLECTION).doc(id);
      writer.set(ref, doc, { merge: true });
      upserts += 1;
    } catch (e) {
      logger.warn("Skipping bad feature", { error: String(e) });
      continue;
    }
  }

  await writer.close();
  return { upserts, deletes, maxObs, maxObjectId };
}

async function readIngestState(): Promise<{ lastSinceISO?: string; lastObjectId?: number }> {
  const snap = await admin.firestore().doc(STATE_DOC_PATH).get();
  if (!snap.exists) return {};
  const data = snap.data() || {};
  return {
    lastSinceISO: typeof (data as any).lastSinceISO === "string" ? (data as any).lastSinceISO : undefined,
    lastObjectId: typeof (data as any).lastObjectId === "number" ? (data as any).lastObjectId : undefined,
  };
}

async function writeIngestState(update: { lastSinceISO?: string; lastObjectId?: number }): Promise<void> {
  await admin.firestore().doc(STATE_DOC_PATH).set(update, { merge: true });
}

// ---------- HTTP Fast-ACK Publisher ----------
export const ingestLocustRunNow = onRequest({ ...LIGHT_OPTS, cors: HTTP_CORS, secrets: [ARCGIS_CLIENT_SECRET_SM] }, async (req, res) => {
  if (!isAdminAuthorized(req)) {
    res.status(401).json({ ok: false, error: "unauthorized" });
    return;
  }
  const forceFull = req.method === "GET"
    ? (req.query.forceFull === "1" || req.query.forceFull === "true")
    : (typeof (req as any).body?.forceFull === "boolean" ? (req as any).body.forceFull : false);
  const direct = req.method === "GET"
    ? (req.query.direct === "1" || req.query.direct === "true")
    : (typeof (req as any).body?.direct === "boolean" ? (req as any).body.direct : false);

  if (direct) {
    // Run the worker pipeline inline (bypass Pub/Sub) for quick verification
    try {
      const state = await readIngestState();
      const sinceUTC = clampSinceFor120d(forceFull ? undefined : (state.lastSinceISO ? new Date(state.lastSinceISO) : undefined));
      const token = await getArcGISToken();
      const { features } = await fetchAllSince(SOURCE_URL, sinceUTC, token);
      const { upserts, deletes, maxObs, maxObjectId } = await mapAndUpsert(features);
      if (maxObs) {
        await writeIngestState({ lastSinceISO: maxObs.toISOString(), lastObjectId: typeof maxObjectId === "number" ? maxObjectId : state.lastObjectId });
      }
      res.status(200).json({ ok: true, mode: "direct", upserts, deletes });
      return;
    } catch (e) {
      logAndRespondError(res, 500, "Direct ingest failed", e);
      return;
    }
  }

  // Default: publish to Pub/Sub worker
  const payload = { forceFull: !!forceFull, requestedAt: new Date().toISOString() };
  try {
    const pubsub = new PubSub({ projectId: PROJECT_ID });
    const topic = pubsub.topic(TOPIC);
    const [messageId] = await topic.publishMessage({ json: payload });
    logger.info("Published", { topic: TOPIC, messageId, payload });
    res.status(202).json({ ok: true, published: { topic: TOPIC, messageId }, payload });
  } catch (e) {
    logAndRespondError(res, 500, "Publish failed", e);
  }
});

// ---------- Pub/Sub Worker ----------
export const ingestLocustV2Worker = onMessagePublished({ ...HEAVY_OPTS, topic: TOPIC, retry: true, secrets: [ARCGIS_CLIENT_SECRET_SM] }, async (event) => {
  logger.info("Worker start");
  let payload: { forceFull?: boolean } = {};
  try {
    const msg: any = (event as any)?.data?.message;
    if (msg?.json) payload = msg.json as { forceFull?: boolean };
    else if (msg?.data) {
      const buf = Buffer.from(msg.data, "base64").toString("utf8");
      try { payload = JSON.parse(buf); } catch { payload = {}; }
    }
  } catch { payload = {}; }

  const forceFull = !!payload.forceFull;

  try {
    const state = await readIngestState();
    const sinceUTC = clampSinceFor120d(forceFull ? undefined : (state.lastSinceISO ? new Date(state.lastSinceISO) : undefined));

    const token = await getArcGISToken();
    const { features } = await fetchAllSince(SOURCE_URL, sinceUTC, token);

    const { upserts, deletes, maxObs, maxObjectId } = await mapAndUpsert(features);
    logger.info(`Upserts ${upserts} Deleted ${deletes}`);

    if (maxObs) {
      await writeIngestState({ lastSinceISO: maxObs.toISOString(), lastObjectId: typeof maxObjectId === "number" ? maxObjectId : state.lastObjectId });
    }
  } catch (e) {
    logger.error("Worker ingest failed", { error: String(e), stack: (e as Error)?.stack });
    throw e; // re-throw so Pub/Sub retry logic kicks in
  }
});

// ---------- Scheduled Ingest (runs automatically every 6 hours) ----------
export const ingestLocustScheduled = onSchedule(
  { ...HEAVY_OPTS, schedule: "every 6 hours", timeZone: "UTC", retryCount: 2, secrets: [ARCGIS_CLIENT_SECRET_SM] },
  async () => {
    logger.info("Scheduled ingest start");
    try {
      const state = await readIngestState();
      const sinceUTC = clampSinceFor120d(state.lastSinceISO ? new Date(state.lastSinceISO) : undefined);

      const token = await getArcGISToken();
      const { features } = await fetchAllSince(SOURCE_URL, sinceUTC, token);

      const { upserts, deletes, maxObs, maxObjectId } = await mapAndUpsert(features);
      logger.info("Scheduled ingest complete", { upserts, deletes });

      if (maxObs) {
        await writeIngestState({ lastSinceISO: maxObs.toISOString(), lastObjectId: typeof maxObjectId === "number" ? maxObjectId : state.lastObjectId });
      }
    } catch (e) {
      logger.error("Scheduled ingest failed", { error: String(e), stack: (e as Error)?.stack });
      throw e; // let Cloud Scheduler retry
    }
  }
);

// ---------- TTL Health Check ----------
export const ttlHealth = onRequest({ ...LIGHT_OPTS, cors: HTTP_CORS }, async (req, res) => {
  if (!isAdminAuthorized(req)) {
    res.status(401).json({ ok: false, error: "unauthorized" });
    return;
  }
  try {
    const db = admin.firestore();
    const limitParam = Number(req.query.limit ?? 3);
    const limit = Number.isFinite(limitParam) && limitParam > 0 ? Math.min(Math.floor(limitParam), 20) : 3;
    const order = typeof req.query.order === "string" && req.query.order ? req.query.order : "obsDate"; // "obsDate" or "expireAt"

    let snap;
    try {
      snap = await db.collection(COLLECTION).orderBy(order as any, "desc").limit(limit).get();
    } catch (e) {
      // Fallback if an index/order issue occurs
      snap = await db.collection(COLLECTION).limit(limit).get();
    }

    const rows = snap.docs.map((d) => {
      const data = d.data() as Record<string, any>;
      const toISO = (v: any) => (v && typeof v.toDate === "function" ? v.toDate().toISOString() : undefined);
      return {
        id: d.id,
        obsDate: toISO(data.obsDate),
        expireAt: toISO(data.expireAt),
        hasExpireAt: !!data.expireAt,
      };
    });

    res.status(200).json({
      ok: true,
      collection: COLLECTION,
      ttlDays: TTL_DAYS,
      orderTried: order,
      sampleCount: rows.length,
      samples: rows,
    });
  } catch (e) {
    logAndRespondError(res, 500, "ttlHealth failed", e);
  }
});

// ---------- Count Observations (diagnostic) ----------
// Returns a breakdown of locustObservations for the last N days (default 90)
// so we can compare server-side truth against the Flutter map's log output.
// Query params:
//   - days: lookback window (default 90)
//   - egyptSamples: how many Egypt docs to include (default 10, max 50)
export const countObservations = onRequest({ ...MEDIUM_OPTS, cors: HTTP_CORS }, async (req, res) => {
  if (!isAdminAuthorized(req)) {
    res.status(401).json({ ok: false, error: "unauthorized" });
    return;
  }
  try {
    const db = admin.firestore();
    const daysParam = Number(req.query.days ?? 90);
    const days = Number.isFinite(daysParam) && daysParam > 0 ? Math.min(Math.floor(daysParam), 365) : 90;
    const egyptMax = Math.min(Number(req.query.egyptSamples ?? 10) || 10, 50);

    const cutoff = new Date(Date.now() - days * 24 * 60 * 60 * 1000);
    const cutoffTs = admin.firestore.Timestamp.fromDate(cutoff);

    // Bound the read: historically this would scan every observation in the
    // window (tens of thousands) which burned memory & billable reads. The
    // diagnostic semantics still work with a cap because it's a sampled view.
    const scanLimit = Math.min(
      Math.max(Number(req.query.limit ?? 10000) || 10000, 100),
      50000
    );
    const qs = await db.collection(COLLECTION)
      .where("obsDate", ">=", cutoffTs)
      .orderBy("obsDate", "desc")
      .limit(scanLimit)
      .get();

    let noLocust = 0;
    let reported = 0;
    let missingGeo = 0;
    let egypt = 0;
    let egyptNoLocust = 0;
    let egyptReported = 0;
    const egyptSamples: Record<string, unknown>[] = [];

    const countryCounts: Record<string, number> = {};

    for (const doc of qs.docs) {
      const data = doc.data() as Record<string, any>;
      const country = typeof data.Country === "string" ? data.Country : "Unknown";
      countryCounts[country] = (countryCounts[country] ?? 0) + 1;

      const isNoLocust = data.RAMSES_Locust_Type === "NO LOCUST";
      const isReported = data.reported === true;
      const hasGeo = !!data.location;

      if (isNoLocust) noLocust++;
      if (isReported) reported++;
      if (!hasGeo) missingGeo++;

      if (country === "Egypt") {
        egypt++;
        if (isNoLocust) egyptNoLocust++;
        if (isReported) egyptReported++;
        if (egyptSamples.length < egyptMax) {
          const toISO = (v: any) => v?.toDate ? v.toDate().toISOString() : undefined;
          egyptSamples.push({
            id: doc.id,
            obsDate: toISO(data.obsDate),
            RAMSES_Locust_Type: data.RAMSES_Locust_Type ?? null,
            Behaviour: data.Behaviour ?? null,
            Maturity: data.Maturity ?? null,
            reported: data.reported ?? false,
            hasLocation: hasGeo,
          });
        }
      }
    }

    const total = qs.size;
    const withLocust = total - noLocust;

    res.status(200).json({
      ok: true,
      days,
      cutoffISO: cutoff.toISOString(),
      scanLimit,
      capped: total >= scanLimit,
      total,
      noLocust,
      withLocust,
      reported,
      missingGeo,
      egypt: { total: egypt, noLocust: egyptNoLocust, withLocust: egypt - egyptNoLocust, reported: egyptReported, samples: egyptSamples },
      topCountries: Object.entries(countryCounts).sort((a, b) => b[1] - a[1]).slice(0, 15).map(([c, n]) => ({ country: c, count: n })),
    });
  } catch (e) {
    logAndRespondError(res, 500, "countObservations failed", e);
  }
});

// ---------- Strip expireAt from existing docs ----------
// Now that TTL is disabled, this endpoint removes stale expireAt fields so
// Firestore's TTL policy (if still active) won't delete surviving documents.
// Query params:
//   - limit: number of docs to scan (default 200, max 1000)
//   - startAfter: document id to start after (for pagination)
//   - dryRun=1 to only count without writing
export const backfillExpireAt = onRequest({ ...MEDIUM_OPTS, cors: HTTP_CORS }, async (req, res) => {
  if (!isAdminAuthorized(req)) {
    res.status(401).json({ ok: false, error: "unauthorized" });
    return;
  }
  try {
    const db = admin.firestore();
    const limitParam = Number(req.query.limit ?? 200);
    const limit = Number.isFinite(limitParam) && limitParam > 0 ? Math.min(Math.floor(limitParam), 1000) : 200;
    const startAfterId = typeof req.query.startAfter === "string" && req.query.startAfter ? String(req.query.startAfter) : undefined;
    const dryRun = req.query.dryRun === "1" || req.query.dryRun === "true";

    let q = db.collection(COLLECTION).orderBy(admin.firestore.FieldPath.documentId()).limit(limit);
    if (startAfterId) {
      const startDoc = await db.collection(COLLECTION).doc(startAfterId).get();
      if (startDoc.exists) q = q.startAfter(startDoc);
    }

    const snap = await q.get();
    if (snap.empty) {
      res.status(200).json({ ok: true, scanned: 0, stripped: 0, nextStartAfter: null });
      return;
    }

    const writer = db.bulkWriter();
    let scanned = 0;
    let stripped = 0;

    for (const d of snap.docs) {
      scanned++;
      const data = d.data() as Record<string, any>;
      if (!data.expireAt) continue;

      if (!dryRun) writer.update(d.ref, { expireAt: admin.firestore.FieldValue.delete() });
      stripped++;
    }

    if (!dryRun) await writer.close();
    const nextStartAfter = snap.docs[snap.docs.length - 1]?.id ?? null;
    res.status(200).json({ ok: true, ttlDays: TTL_DAYS, scanned, stripped, dryRun, nextStartAfter });
  } catch (e) {
    logAndRespondError(res, 500, "backfillExpireAt failed", e);
  }
});

// ---------- Move scheduled → approved ----------
// When a document in `scheduledLocustObservations/{docId}` has Verified === "Approved",
// copy it to `locustObservations/{docId}` (keeping the same id) and delete the source.
// We handle both: created-as-approved and updated-to-approved.

async function moveIfApproved(docId: string): Promise<void> {
  const db = admin.firestore();
  const sourceRef = db.collection("scheduledLocustObservations").doc(docId);
  const targetRef = db.collection("locustObservations").doc(docId);

  await db.runTransaction(async (tx) => {
    const snap = await tx.get(sourceRef);
    if (!snap.exists) return;
    const data = snap.data() as Record<string, unknown> | undefined;
    if (!data) return;
    const v = (data as any).Verified;
    if (typeof v !== "string" || v !== "Approved") return;

    tx.set(targetRef, data, { merge: false });
    tx.delete(sourceRef);
  });
}

export const moveApprovedObservationOnCreate = onDocumentCreated({ ...LIGHT_OPTS, document: "scheduledLocustObservations/{docId}" }, async (event) => {
  const docId = event.params.docId as string;
  const snap = event.data;
  if (!snap) return;
  const data = snap.data() as Record<string, unknown> | undefined;
  const verified = (data as any)?.Verified;
  if (typeof verified === "string" && verified === "Approved") {
    await moveIfApproved(docId);
  }
});

export const moveApprovedObservationOnUpdate = onDocumentUpdated({ ...LIGHT_OPTS, document: "scheduledLocustObservations/{docId}" }, async (event) => {
  const before = (event.data?.before?.data() as any) ?? {};
  const after = (event.data?.after?.data() as any) ?? {};
  // Only act on transition to Approved
  if (before?.Verified === "Approved") return;
  if (after?.Verified !== "Approved") return;
  const docId = event.params.docId as string;
  await moveIfApproved(docId);
});

// ---------- Haversine helper (km) ----------
function haversineKm(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const R = 6371; // Earth radius in km
  const toRad = (d: number) => (d * Math.PI) / 180;
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) ** 2;
  return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

// ---------- Geohash encoding (Z-order Morton on quantized lat/lon) ----------
// Firestore doesn't support 2D spatial queries on GeoPoint subfields, so we
// persist a coarse integer bucket alongside each device. `notifyNearby` filters
// on this bucket first (single-field inequality, cheap) and then refines with
// haversine. 1° lat × 1° lon ≈ 111 km near the equator, which is wider than the
// default 100km alert radius — so a ±1 bucket search on each axis fully covers
// the alert zone. We encode (latBucket, lonBucket) as a Z-order curve so that
// a single `>=…<` range query covers a 2×2 block of cells, and we issue up to
// four such queries per alert to cover the 3×3 neighborhood (cheaper than 9
// point lookups).
//
// See MAX_ALERT_RADIUS_KM for the hard cap this scheme supports.
const MAX_ALERT_RADIUS_KM = 500;

function quantize(lat: number, lon: number): { latBucket: number; lonBucket: number } {
  // Clamp to valid ranges; shift lon to [0, 360) so it's non-negative for bit math.
  const clampedLat = Math.max(-90, Math.min(90, lat));
  const clampedLon = ((lon % 360) + 360) % 360;
  const latBucket = Math.floor(clampedLat + 90); // 0..180
  const lonBucket = Math.floor(clampedLon);       // 0..359
  return { latBucket, lonBucket };
}

function mortonEncode(latBucket: number, lonBucket: number): number {
  // Interleave the low 9 bits of each coord; 2^9 = 512 > 360/180, so safe.
  let x = latBucket & 0x1ff;
  let y = lonBucket & 0x1ff;
  x = (x | (x << 8)) & 0x00ff00ff;
  x = (x | (x << 4)) & 0x0f0f0f0f;
  x = (x | (x << 2)) & 0x33333333;
  x = (x | (x << 1)) & 0x55555555;
  y = (y | (y << 8)) & 0x00ff00ff;
  y = (y | (y << 4)) & 0x0f0f0f0f;
  y = (y | (y << 2)) & 0x33333333;
  y = (y | (y << 1)) & 0x55555555;
  return x | (y << 1);
}

// ---------- Register Push Device ----------
// Called by the Flutter app to upsert a device in the Push_notifications collection.
// Payload: { installID, fcmToken, latitude, longitude, notificationDistanceKm }
//
// Security model (no Firebase Auth — the app has no account concept):
//   - `enforceAppCheck` rejects calls from non-app clients (curl, bots,
//     scraped API keys). This is the primary abuse-prevention boundary.
//   - Strict input validation below: oversize / NaN / out-of-range values
//     are rejected before any Firestore write.
//   - `installID` is generated client-side as a random UUID, so it isn't
//     guessable by a hostile peer. Combined with App Check, that makes
//     token-hijacking impractical without compromising a real device.
export const registerPushDevice = onCall(
  { ...LIGHT_OPTS, enforceAppCheck: ENFORCE_APP_CHECK },
  async (request) => {
  const data = request.data ?? {};
  const { installID, fcmToken, latitude, longitude, notificationDistanceKm } = data;

  if (typeof installID !== "string" || installID.length < 8 || installID.length > 128) {
    throw new HttpsError("invalid-argument", "installID is required");
  }
  if (typeof fcmToken !== "string" || fcmToken.length < 16 || fcmToken.length > 4096) {
    throw new HttpsError("invalid-argument", "fcmToken is required");
  }
  if (typeof latitude !== "number" || !Number.isFinite(latitude) || latitude < -90 || latitude > 90) {
    throw new HttpsError("invalid-argument", "latitude must be a number in [-90, 90]");
  }
  if (typeof longitude !== "number" || !Number.isFinite(longitude) || longitude < -180 || longitude > 180) {
    throw new HttpsError("invalid-argument", "longitude must be a number in [-180, 180]");
  }

  // ── Rate limiting ──
  // Prevent a compromised App Check token from flooding the collection.
  // Allow at most 10 registrations per installID per rolling hour. The
  // counter is stored on the Push_notifications document itself, so no
  // extra collection or external service is required.
  const RATE_LIMIT_WINDOW_MS = 60 * 60 * 1000; // 1 hour
  const RATE_LIMIT_MAX = 10;
  const db = admin.firestore();
  const ref = db.collection("Push_notifications").doc(installID);

  const existing = await ref.get();
  if (existing.exists) {
    const d = existing.data() as Record<string, any> | undefined;
    const lastRegistrations: number[] = Array.isArray(d?.recentRegistrations)
      ? (d!.recentRegistrations as number[])
      : [];
    const now = Date.now();
    const recent = lastRegistrations.filter((ts: number) => now - ts < RATE_LIMIT_WINDOW_MS);
    if (recent.length >= RATE_LIMIT_MAX) {
      logger.warn("registerPushDevice rate limited", { installID: installID.slice(0, 8) });
      throw new HttpsError("resource-exhausted", "Too many registration attempts. Try again later.");
    }
  }

  // Bound the notification distance server-side so a client can't opt-in to a
  // huge fan-out. 500km is comfortably larger than any realistic alerting zone
  // and keeps each notification's scan region bounded.
  const rawDist = typeof notificationDistanceKm === "number" ? notificationDistanceKm : 100;
  const boundedDist = Math.max(1, Math.min(rawDist, MAX_ALERT_RADIUS_KM));

  const { latBucket, lonBucket } = quantize(latitude, longitude);
  const geoBucket = mortonEncode(latBucket, lonBucket);

  await ref.set(
    {
      installID,
      fcmToken,
      location: new admin.firestore.GeoPoint(latitude, longitude),
      // Flat coordinates + geohash bucket so server functions can narrow the
      // candidate set without scanning every registered device.
      lat: latitude,
      lon: longitude,
      latBucket,
      lonBucket,
      geoBucket,
      notificationDistanceKm: boundedDist,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      // Rate-limit bookkeeping: append current timestamp, trim to window.
      recentRegistrations: admin.firestore.FieldValue.arrayUnion(Date.now()),
    },
    { merge: true }
  );

  // Trim old timestamps outside the window (fire-and-forget; not critical path).
  try {
    const snap = await ref.get();
    const arr: number[] = (snap.data()?.recentRegistrations as number[]) || [];
    const now = Date.now();
    const trimmed = arr.filter((ts: number) => now - ts < RATE_LIMIT_WINDOW_MS);
    if (trimmed.length < arr.length) {
      await ref.update({ recentRegistrations: trimmed });
    }
  } catch (e) {
    logger.warn("Rate limit trim failed (non-critical)", { error: String(e) });
  }

  logger.info("Push device registered", { installID: installID.slice(0, 8), lat: latitude, lon: longitude });
  return { success: true };
});

// ---------- Notify nearby devices when a new locust observation lands ----------
//
// Design notes (performance):
// - We first narrow candidates by `geoBucket` using a small set of Firestore
//   `>=` / `<=` range reads covering the 3×3 lat/lon bucket neighborhood around
//   the observation. For a 500km cap that's far fewer documents than the full
//   collection scan we used to do.
// - We then filter by haversine distance against each device's personal
//   `notificationDistanceKm`.
// - We fall back to a capped full scan only for old devices without a
//   `geoBucket` field (pre-migration), and bound that scan with `.limit()`.
// - FCM sends use `sendEachForMulticast` (up to 500 tokens per call), drastically
//   reducing round-trips compared to per-token `send()`.
export const notifyNearbyOnLocustCreate = onDocumentCreated(
  { ...MEDIUM_OPTS, document: "locustObservations/{docId}" },
  async (event) => {
    const docId = event.params.docId as string;
    const data = event.data?.data() as Record<string, unknown> | undefined;
    if (!data) return;

    const obsGeo = data.location as admin.firestore.GeoPoint | undefined;
    if (!obsGeo) {
      logger.warn("notifyNearby: no location on doc", { docId });
      return;
    }

    const db = admin.firestore();

    // Compute 3×3 neighborhood of lat/lon buckets. Each cell is ~111km wide, so
    // the 3×3 block covers ~±111km (for a single ring) — wide enough for a 100km
    // alert but not for the 500km max. For very large radii we widen the ring
    // dynamically so we never miss a device.
    const { latBucket: obsLatBucket, lonBucket: obsLonBucket } = quantize(
      obsGeo.latitude,
      obsGeo.longitude
    );
    // Ring radius in buckets: 1 bucket ≈ 111km; round up so a 100km alert uses
    // one ring, a 500km alert uses five.
    const ring = Math.min(Math.ceil(MAX_ALERT_RADIUS_KM / 111), 6);

    const candidateDocs = new Map<string, admin.firestore.QueryDocumentSnapshot>();

    // One Firestore query per lat row — `where('latBucket', '==', x)` + `where('lonBucket' in [lon-r..lon+r])`.
    // Firestore's `in` supports up to 30 values, so we chunk the lon list into
    // groups of 30. We use `lonBucket` equality via `in` so each query uses the
    // composite index `(latBucket, lonBucket)` without range/inequality locks.
    const lonOffsets: number[] = [];
    for (let d = -ring; d <= ring; d++) {
      lonOffsets.push(((obsLonBucket + d) % 360 + 360) % 360);
    }

    // Collect lat buckets in the ring, clamped to the valid [0,180] range.
    const latBuckets: number[] = [];
    for (let d = -ring; d <= ring; d++) {
      const l = obsLatBucket + d;
      if (l >= 0 && l <= 180) latBuckets.push(l);
    }

    const IN_CHUNK = 30;
    const fetchPromises: Promise<void>[] = [];
    for (const lat of latBuckets) {
      for (let i = 0; i < lonOffsets.length; i += IN_CHUNK) {
        const lonsChunk = lonOffsets.slice(i, i + IN_CHUNK);
        fetchPromises.push(
          db
            .collection("Push_notifications")
            .where("latBucket", "==", lat)
            .where("lonBucket", "in", lonsChunk)
            .limit(500)
            .get()
            .then((snap) => {
              for (const d of snap.docs) candidateDocs.set(d.id, d);
            })
            .catch((e) => {
              // If the composite index isn't built yet, fail open and let the
              // legacy scan below pick up the slack. Logged so we notice.
              logger.warn("notifyNearby: bucket query failed, will fall back", {
                lat,
                lons: lonsChunk.length,
                error: String(e),
              });
            })
        );
      }
    }
    await Promise.all(fetchPromises);

    // Legacy fallback for devices without geoBucket (older registrations).
    // Capped to avoid unbounded reads; once all clients re-register, this loop
    // will return 0 docs.
    try {
      const legacy = await db
        .collection("Push_notifications")
        .where("latBucket", "==", null)
        .limit(500)
        .get();
      for (const d of legacy.docs) candidateDocs.set(d.id, d);
    } catch {
      // Firestore doesn't natively support `== null` on a missing field in all
      // cases; swallow quietly. Newer devices always have geoBucket.
    }

    if (candidateDocs.size === 0) {
      logger.info("notifyNearby: no candidate devices", { docId });
      return;
    }

    // Haversine filter + token collection.
    const tokenToDistKm = new Map<string, number>();
    const tokenToDocId = new Map<string, string>();
    for (const deviceDoc of candidateDocs.values()) {
      const dev = deviceDoc.data();
      const devGeo = dev.location as admin.firestore.GeoPoint | undefined;
      const token = dev.fcmToken as string | undefined;
      if (!devGeo || !token) continue;

      const distKm = haversineKm(
        obsGeo.latitude,
        obsGeo.longitude,
        devGeo.latitude,
        devGeo.longitude
      );
      const maxDist =
        typeof dev.notificationDistanceKm === "number" ? dev.notificationDistanceKm : 100;
      if (distKm > maxDist) continue;

      tokenToDistKm.set(token, distKm);
      tokenToDocId.set(token, deviceDoc.id);
    }

    const tokens = Array.from(tokenToDistKm.keys());
    if (tokens.length === 0) {
      logger.info("notifyNearby: no devices in range", {
        docId,
        candidates: candidateDocs.size,
      });
      return;
    }

    // Batched FCM multicast: one RPC per 500 tokens instead of one per token.
    let successCount = 0;
    let failureCount = 0;
    const staleDocIds = new Set<string>();

    const BATCH = 500;
    for (let i = 0; i < tokens.length; i += BATCH) {
      const batch = tokens.slice(i, i + BATCH);
      const multicast: admin.messaging.MulticastMessage = {
        tokens: batch,
        notification: {
          title: "Locust Swarm Alert",
          body: "A new locust observation was reported near your location.",
        },
        data: {
          docId,
          latitude: String(obsGeo.latitude),
          longitude: String(obsGeo.longitude),
        },
      };
      try {
        const resp = await admin.messaging().sendEachForMulticast(multicast);
        successCount += resp.successCount;
        failureCount += resp.failureCount;
        resp.responses.forEach((r, idx) => {
          if (r.success) return;
          const code: string | undefined = (r.error as any)?.errorInfo?.code ?? (r.error as any)?.code;
          if (
            code === "messaging/registration-token-not-registered" ||
            code === "messaging/invalid-registration-token"
          ) {
            const docIdToDelete = tokenToDocId.get(batch[idx]);
            if (docIdToDelete) staleDocIds.add(docIdToDelete);
          }
        });
      } catch (e) {
        failureCount += batch.length;
        logger.warn("FCM multicast failed", { docId, error: String(e) });
      }
    }

    // Clean up stale device registrations. Fire-and-forget: not critical to the
    // send path, and bounded by the number of failed tokens in this run.
    if (staleDocIds.size > 0) {
      const writer = db.bulkWriter();
      for (const id of staleDocIds) {
        writer.delete(db.collection("Push_notifications").doc(id));
      }
      writer.close().catch((e) =>
        logger.warn("stale token cleanup failed", { error: String(e) })
      );
    }

    logger.info("FCM notifications sent", {
      docId,
      candidates: candidateDocs.size,
      targets: tokens.length,
      success: successCount,
      failure: failureCount,
      staleCleaned: staleDocIds.size,
    });
  }
);

// ---------- Track Impact Stats ----------
// Maintains a persistent counter of all positive sightings and unique regions
export const trackImpactStatsOnCreate = onDocumentCreated({ ...LIGHT_OPTS, document: "locustObservations/{docId}" }, async (event) => {
  const snap = event.data;
  if (!snap) return;
  const data = snap.data();
  if (!data) return;

  const typeVal = data.RAMSES_Locust_Type ? String(data.RAMSES_Locust_Type).toUpperCase() : "";
  if (typeVal === "NO LOCUST") return;

  const db = admin.firestore();
  const statsRef = db.doc("metadata/impactStats");
  const updates: any = {
    totalPositiveSightings: admin.firestore.FieldValue.increment(1),
  };

  const country = data.Country || data.country || data.cntry;
  if (country && typeof country === "string" && country.trim() !== "") {
    updates.monitoredRegions = admin.firestore.FieldValue.arrayUnion(country.trim());
  }

  try {
    await statsRef.set(updates, { merge: true });
  } catch (err) {
    logger.error("Failed to update impactStats", { error: String(err) });
  }

  // --- Live Ticker Update Logic ---
  // Only process if there's a valid location
  const loc = data.location as admin.firestore.GeoPoint | undefined;
  if (loc && loc.latitude != null && loc.longitude != null) {
    let locationName = country ? country.trim() : "Unknown Region";
    
    // We consider it a bulk sync if we see the OBJECTID field from ArcGIS, 
    // or we can simply rely on a quick timeout fetch for reverse-geocoding.
    const isBulkArcGis = data.OBJECTID !== undefined || data.Report_ID !== undefined;
    
    if (!isBulkArcGis) {
      try {
        const url = `https://nominatim.openstreetmap.org/reverse?format=json&lat=${loc.latitude}&lon=${loc.longitude}&zoom=10`;
        const res = await fetch(url, {
          headers: {
            'User-Agent': 'FieldFriend-TickerBot/1.0',
            'Accept-Language': 'en'
          },
          signal: AbortSignal.timeout(3000) // 3 second timeout
        });
        
        if (res.ok) {
          const geoData = await res.json() as any;
          if (geoData && geoData.display_name) {
            const parts = geoData.display_name.split(',');
            if (parts.length > 0) {
              locationName = parts.slice(0, 2).join(',').trim();
            }
          }
        }
      } catch (err) {
        logger.warn("Reverse geocoding failed or timed out", { error: String(err) });
        // Fallback to the country or Unknown Region (already set above)
      }
    }

    // Determine risk level based on type/behaviour
    const tVal = typeVal;
    let risk = "Low";
    if (tVal.includes('SWARM')) risk = "High";
    else if (tVal.includes('BAND')) risk = "Medium";
    
    let typeDisplay = data.RAMSES_Locust_Type || "Locust";
    if (data.Behaviour && data.Behaviour !== 'N/A') {
      typeDisplay = `${data.Behaviour} ${typeDisplay}`;
    }

    const obsDate = data.obsDate ? (data.obsDate as admin.firestore.Timestamp).toDate().toISOString() : new Date().toISOString();

    const newSighting = {
      id: event.params.docId,
      location: locationName,
      type: typeDisplay,
      risk: risk,
      date: obsDate
    };

    const tickerRef = db.doc("metadata/liveTicker");
    try {
      await db.runTransaction(async (tx) => {
        const tickerSnap = await tx.get(tickerRef);
        let currentSightings: any[] = [];
        if (tickerSnap.exists) {
          const tickerData = tickerSnap.data();
          if (tickerData && Array.isArray(tickerData.sightings)) {
            currentSightings = tickerData.sightings;
          }
        }
        
        // Add new sighting to the front
        currentSightings.unshift(newSighting);
        
        // Keep only top 20
        if (currentSightings.length > 20) {
          currentSightings = currentSightings.slice(0, 20);
        }
        
        tx.set(tickerRef, { sightings: currentSightings }, { merge: true });
      });
      logger.info("Updated liveTicker with new sighting", { docId: event.params.docId });
    } catch (err) {
      logger.error("Failed to update liveTicker", { error: String(err) });
    }
  }
});
