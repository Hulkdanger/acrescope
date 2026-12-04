-- PostGIS + risk tiles (matches AcreScope app: 0.25° squares around lat/lng)
CREATE EXTENSION IF NOT EXISTS postgis;

CREATE TABLE IF NOT EXISTS risk_tiles (
  doc_id TEXT PRIMARY KEY,
  lat DOUBLE PRECISION NOT NULL,
  lng DOUBLE PRECISION NOT NULL,
  risk_score DOUBLE PRECISION NOT NULL DEFAULT 0,
  grid_date TEXT,
  features JSONB,
  geom geometry(Polygon, 4326) NOT NULL,
  synced_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS risk_tiles_geom_gix ON risk_tiles USING GIST (geom);

COMMENT ON TABLE risk_tiles IS 'Risk grid cells synced from Firestore collection riskTiles; geom = 0.25° square around (lat,lng)';
