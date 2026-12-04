#!/usr/bin/env node
/* convert_geojson.js  ▸  turns ramses_obs.geojson ➜ locust_firestore.json */

'use strict';
const fs = require('fs');
const path = require('path');

/* 1) Make sure the source file exists ―――――――――――――――――――――――――――――― */
const SRC = path.join(__dirname, 'ramses_obs.geojson');
if (!fs.existsSync(SRC)) {
  console.error('✖  ramses_obs.geojson not found – run download_locust.sh first');
  process.exit(1);
}

/* 2) Read the GeoJSON in one gulp ――――――――――――――――――――――――――――――――― */
const geo = JSON.parse(fs.readFileSync(SRC, 'utf8'));

/* 3) Convert every feature to a Firestore-ready document ――――――――――― */
function toDoc(feature) {
  const p            = feature.properties || {};
  const coords       = feature.geometry && feature.geometry.coordinates;
  const lng          = Array.isArray(coords) ? coords[0] : null;
  const lat          = Array.isArray(coords) ? coords[1] : null;

  return {
    _id      : String(p.OBJECTID || p.id || Date.now() + Math.random()),
    location : { latitude: lat, longitude: lng },
    obsDate  : p.obs_date || p.date || null,
    country  : p.cntry    || p.country || null,
    phase    : p.phase    || null,
    raw      : p                               // keep all original attrs
  };
}

const docs = geo.features.map(toDoc);

/* 4) Write the output JSON array ――――――――――――――――――――――――――――――――― */
const OUT = path.join(__dirname, 'locust_firestore.json');
fs.writeFileSync(OUT, JSON.stringify(docs, null, 2));
console.log(`✅  Wrote ${docs.length} docs to locust_firestore.json`);



