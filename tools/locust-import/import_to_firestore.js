'use strict';

/* ── 1. dependencies ─────────────────────────────────────────── */
const admin = require('firebase-admin');
const https = require('https');
const { URL } = require('url');

/* ── 2. Firebase Admin init ───────────────────────────────────
 * Authenticate via Application Default Credentials. Run one of:
 *   gcloud auth application-default login
 *   GOOGLE_APPLICATION_CREDENTIALS=/secure/path/sa.json node import_to_firestore.js
 * Never commit a service-account key alongside this script.
 */
admin.initializeApp({ credential: admin.credential.applicationDefault() });
const db = admin.firestore();

/* ── 3. ArcGIS service params ────────────────────────────────── */
const BASE =
  'https://services5.arcgis.com/sjP4Ugu5s0dZWLjd/ArcGIS/rest/services/' +
  'Ramses_Observations_Dashboard_View/FeatureServer/0/query';
const PAGE = 2000;       // server limit
let   off  = 0;

/* ── 4. tiny wrapper around https.get that returns a Promise ─── */
function fetchJSON(u) {
  return new Promise((res, rej) =>
    https.get(u, r => {
      let data = '';
      r.on('data', d => (data += d));
      r.on('end', () => {
        try   { res(JSON.parse(data)); }
        catch (e) { rej(new Error('Bad JSON from server')); }
      });
    }).on('error', rej)
  );
}

/* ── 5. stream every page straight into Firestore ────────────── */
(async () => {
  let total = 0;
  while (true) {
    const url = new URL(BASE);
    url.searchParams.set('where', '1=1');
    url.searchParams.set('outFields', '*');
    url.searchParams.set('f', 'geojson');
    url.searchParams.set('resultRecordCount', PAGE);
    url.searchParams.set('resultOffset', off);

    const json = await fetchJSON(url);
    const feats = json.features || [];
    if (!feats.length) break;               // no more data

    const batch = db.batch();
    feats.forEach(f => {
      const p            = f.properties || {};
      const [lng, lat]   = f.geometry?.coordinates || [null, null];

      const doc = {
        location : new admin.firestore.GeoPoint(lat, lng),
        obsDate  : p.obs_date
          ? admin.firestore.Timestamp.fromDate(new Date(p.obs_date))
          : null,
        country  : p.cntry || p.country || null,
        phase    : p.phase  || null,
        raw      : p
      };

      const id  = String(p.OBJECTID || p.id || `${Date.now()}-${Math.random()}`);
      batch.set(db.collection('locustObservations').doc(id), doc);
    });

    await batch.commit();
    total += feats.length;
    console.log(`  ✓ ${total} features imported…`);

    if (!json.exceededTransferLimit) break;
    off += PAGE;
  }

  console.log('✅  Finished. Imported', total, 'features.');
  process.exit(0);
})();






