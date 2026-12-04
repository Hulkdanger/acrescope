#!/usr/bin/env bash
# download_locust.sh  – pull FAO Ramses layer into ramses_obs.geojson

set -euo pipefail

BASE="https://services5.arcgis.com/sjP4Ugu5s0dZWLjd/ArcGIS/rest/services/Ramses_Observations_Dashboard_View/FeatureServer/0"
OUT="ramses_obs.geojson"
PAGE=2000
OFF=0

echo '{ "type": "FeatureCollection", "features": [' > "$OUT"

while true; do
  echo "Fetching offset $OFF …"
  PAGE_JSON=$(curl -sG "$BASE/query" \
                 --data-urlencode where=1=1 \
                 --data-urlencode outFields=* \
                 --data-urlencode f=geojson \
                 --data-urlencode resultRecordCount=$PAGE \
                 --data-urlencode resultOffset=$OFF)

  # how many features in this page?
  FEATURES=$(grep -c '"type":"Feature"' <<<"$PAGE_JSON")

  # nothing returned  → we're done
  if [[ "$FEATURES" -eq 0 ]]; then
    break
  fi

  # strip wrapper lines (first & last) so we can concatenate pages
  sed -E '1d;$d' <<<"$PAGE_JSON" >> "$OUT"

  OFF=$((OFF + PAGE))
  echo ',' >> "$OUT"          # comma between each page
  sleep 0.5                   # polite pause; adjust or remove if desired
done

echo ']}' >> "$OUT"
COUNT=$(grep -c '"type":"Feature"' "$OUT")
echo "✅  Saved $COUNT features to $OUT"


