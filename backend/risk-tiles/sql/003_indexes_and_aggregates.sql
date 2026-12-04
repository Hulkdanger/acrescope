-- Performance helpers for the risk_tiles table.
--
-- The base schema in 001_schema.sql already adds a GIST index on `geom`, which
-- Martin uses for its bbox lookups at every zoom. These extra objects handle
-- the other access patterns we observed in production:
--
--   1. Date windowed lookups (`grid_date BETWEEN ... AND ...`). Martin pushes
--      filter expressions into SQL; without a btree on grid_date each tile
--      performs a full scan of the matching bbox.
--   2. Risk colouring and hotspot queries typically filter by
--      `risk_score > threshold`. A partial btree catches the common case.
--   3. Low-zoom tiles (z 0-5) would otherwise return tens of thousands of tiny
--      squares per tile, bloating the vector tile and crushing mobile
--      rendering. We pre-aggregate into ~1° cells for overview zooms.

CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE INDEX IF NOT EXISTS risk_tiles_grid_date_idx
  ON risk_tiles (grid_date);

-- Partial index: most queries only care about tiles above a threshold.
-- Using a WHERE clause keeps the index slim.
CREATE INDEX IF NOT EXISTS risk_tiles_risk_score_hot_idx
  ON risk_tiles (risk_score)
  WHERE risk_score > 0;

-- Composite for the common "date window + bbox" pattern in Martin.
CREATE INDEX IF NOT EXISTS risk_tiles_grid_date_geom_idx
  ON risk_tiles USING GIST (geom, grid_date);

-- ----------------------------------------------------------------------------
-- Low-zoom aggregate: collapse 0.25° cells into ~0.5° super-cells so that tiles
-- rendered at zoom < 5 only need to scan a few thousand rows instead of
-- hundreds of thousands. Refreshed from the same sync run (see `sync.js`).
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS risk_tiles_low_zoom (
  -- Coarse cell key: floor(lat)/floor(lng)/grid_date.
  doc_id TEXT PRIMARY KEY,
  lat_bucket DOUBLE PRECISION NOT NULL,
  lng_bucket DOUBLE PRECISION NOT NULL,
  grid_date TEXT,
  -- Summary statistics over the ~16 fine cells in this bucket.
  risk_score_max DOUBLE PRECISION NOT NULL DEFAULT 0,
  risk_score_avg DOUBLE PRECISION NOT NULL DEFAULT 0,
  cell_count INTEGER NOT NULL DEFAULT 0,
  geom geometry(Polygon, 4326) NOT NULL,
  refreshed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS risk_tiles_low_zoom_geom_gix
  ON risk_tiles_low_zoom USING GIST (geom);

CREATE INDEX IF NOT EXISTS risk_tiles_low_zoom_grid_date_idx
  ON risk_tiles_low_zoom (grid_date);

-- Refresh procedure: recomputes the aggregate from the base table. Safe to run
-- inside the same transaction as an incremental sync — the operation is
-- O(N) over risk_tiles and typically finishes in <30s on a few hundred
-- thousand rows.
CREATE OR REPLACE FUNCTION refresh_risk_tiles_low_zoom() RETURNS void AS $$
BEGIN
  DELETE FROM risk_tiles_low_zoom;

  INSERT INTO risk_tiles_low_zoom (
    doc_id, lat_bucket, lng_bucket, grid_date,
    risk_score_max, risk_score_avg, cell_count, geom, refreshed_at
  )
  SELECT
    ((floor(lat * 2.0) / 2.0)::text || ':' || (floor(lng * 2.0) / 2.0)::text || ':' || COALESCE(grid_date, '')) AS doc_id,
    (floor(lat * 2.0) / 2.0)::double precision AS lat_bucket,
    (floor(lng * 2.0) / 2.0)::double precision AS lng_bucket,
    grid_date,
    MAX(risk_score) AS risk_score_max,
    AVG(risk_score) AS risk_score_avg,
    COUNT(*)::int AS cell_count,
    ST_MakeEnvelope(
      (floor(lng * 2.0) / 2.0)::double precision,
      (floor(lat * 2.0) / 2.0)::double precision,
      (floor(lng * 2.0) / 2.0)::double precision + 0.5,
      (floor(lat * 2.0) / 2.0)::double precision + 0.5,
      4326
    ) AS geom,
    NOW() AS refreshed_at
  FROM risk_tiles
  GROUP BY floor(lat * 2.0) / 2.0, floor(lng * 2.0) / 2.0, grid_date;
END;
$$ LANGUAGE plpgsql;

COMMENT ON TABLE risk_tiles_low_zoom IS 'Pre-aggregated 0.5° cells for zoom < 5 overview tiles.';
COMMENT ON FUNCTION refresh_risk_tiles_low_zoom() IS 'Rebuilds risk_tiles_low_zoom from risk_tiles; call after sync.';

-- ----------------------------------------------------------------------------
-- Sync state: allows incremental syncs from Firestore using an updatedAt
-- watermark. See sync.js for the companion logic.
-- ----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS sync_state (
  collection TEXT PRIMARY KEY,
  last_updated_at TIMESTAMPTZ,
  last_doc_id TEXT,
  last_run_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE sync_state IS 'Watermark + cursor for incremental Firestore → Postgres syncs.';
