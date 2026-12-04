#!/usr/bin/env bash
#
# Build a static PMTiles archive for `risk_tiles` that can be served from any
# object store (GCS, S3, Cloud Storage + Cloud CDN) so the Flutter client
# fetches ready-made tiles instead of hitting Martin/PostGIS on every pan.
#
# Why PMTiles? Single-file, HTTP range-requestable, trivially cacheable by a
# CDN. For a coverage like "risk tiles for the whole globe at z0-8" this is
# measured in tens of MB and effectively free to serve once in cache.
#
# Dependencies (install once):
#   - PostgreSQL client (psql)
#   - ogr2ogr (GDAL)
#   - tippecanoe (https://github.com/felt/tippecanoe)
#   - pmtiles CLI (go install github.com/protomaps/go-pmtiles/...@latest)
#
# Env:
#   DATABASE_URL       required, same URL the sync job uses
#   OUTPUT_DIR         default ./pmtiles-out
#   MIN_ZOOM           default 0
#   MAX_ZOOM           default 8
#   LAYER_NAME         default risk_tiles
#
# Usage:
#   DATABASE_URL=postgres://... ./scripts/export_pmtiles.sh
#
# Output:
#   $OUTPUT_DIR/risk_tiles.pmtiles

set -euo pipefail

: "${DATABASE_URL:?DATABASE_URL is required}"
OUTPUT_DIR="${OUTPUT_DIR:-./pmtiles-out}"
MIN_ZOOM="${MIN_ZOOM:-0}"
MAX_ZOOM="${MAX_ZOOM:-8}"
LAYER_NAME="${LAYER_NAME:-risk_tiles}"

mkdir -p "$OUTPUT_DIR"

echo "[1/4] Exporting risk_tiles to GeoJSON (this can take a minute)"
ogr2ogr \
  -f GeoJSON \
  "$OUTPUT_DIR/risk_tiles.geojson" \
  PG:"$DATABASE_URL" \
  -sql "SELECT doc_id, lat, lng, risk_score, grid_date, geom FROM risk_tiles"

echo "[2/4] Exporting low-zoom aggregate"
ogr2ogr \
  -f GeoJSON \
  "$OUTPUT_DIR/risk_tiles_low_zoom.geojson" \
  PG:"$DATABASE_URL" \
  -sql "SELECT doc_id, lat_bucket AS lat, lng_bucket AS lng, risk_score_max AS risk_score, grid_date, geom FROM risk_tiles_low_zoom"

echo "[3/4] Building MBTiles with tippecanoe"
# --drop-densest-as-needed keeps tile size bounded at low zooms.
# --coalesce-densest-as-needed merges adjacent same-attribute features.
tippecanoe \
  --output "$OUTPUT_DIR/risk_tiles.mbtiles" \
  --force \
  --minimum-zoom="$MIN_ZOOM" \
  --maximum-zoom="$MAX_ZOOM" \
  --drop-densest-as-needed \
  --coalesce-densest-as-needed \
  --extend-zooms-if-still-dropping \
  --name="AcreScope risk tiles" \
  --layer="$LAYER_NAME" \
  "$OUTPUT_DIR/risk_tiles.geojson"

# Splice the low-zoom aggregate in as z0-4 when we have it, so overview tiles
# render the coarse grid instead of dense individual cells.
if [ -s "$OUTPUT_DIR/risk_tiles_low_zoom.geojson" ]; then
  echo "  merging low-zoom aggregate as overview layer"
  tippecanoe \
    --output "$OUTPUT_DIR/risk_tiles_low_zoom.mbtiles" \
    --force \
    --minimum-zoom=0 \
    --maximum-zoom=4 \
    --name="AcreScope risk overview" \
    --layer="${LAYER_NAME}_overview" \
    "$OUTPUT_DIR/risk_tiles_low_zoom.geojson"
  tile-join \
    --force \
    --output "$OUTPUT_DIR/risk_tiles_combined.mbtiles" \
    "$OUTPUT_DIR/risk_tiles.mbtiles" \
    "$OUTPUT_DIR/risk_tiles_low_zoom.mbtiles"
  mv "$OUTPUT_DIR/risk_tiles_combined.mbtiles" "$OUTPUT_DIR/risk_tiles.mbtiles"
fi

echo "[4/4] Converting to PMTiles for CDN-friendly serving"
pmtiles convert \
  "$OUTPUT_DIR/risk_tiles.mbtiles" \
  "$OUTPUT_DIR/risk_tiles.pmtiles"

echo
echo "Done. Upload $OUTPUT_DIR/risk_tiles.pmtiles to your object store."
echo "Example:"
echo "  gsutil -h 'Cache-Control: public, max-age=3600, immutable' cp \\"
echo "    $OUTPUT_DIR/risk_tiles.pmtiles gs://your-bucket/risk_tiles.pmtiles"
