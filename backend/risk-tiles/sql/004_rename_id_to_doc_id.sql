-- Martin / PostGIS MVT: ST_AsMVT treats a column literally named `id` as the
-- vector feature identifier and requires it to be smallint/int/bigint.
-- Firestore document IDs live in a TEXT column — that mismatch caused:
--   ERROR: mvt_agg_transfn: Could not find column 'id' of integer type
--
-- Rename to doc_id so the Firestore id is a normal MVT tag; Martin does not
-- reserve `doc_id` as a feature-id column name.

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'risk_tiles' AND column_name = 'id'
  ) THEN
    ALTER TABLE risk_tiles RENAME COLUMN id TO doc_id;
  END IF;

  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'risk_tiles_low_zoom' AND column_name = 'id'
  ) THEN
    ALTER TABLE risk_tiles_low_zoom RENAME COLUMN id TO doc_id;
  END IF;
END $$;
