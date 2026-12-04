-- Row Level Security + least-privilege roles for the risk_tiles backend.
--
-- Run as postgres superuser on database `gis` AFTER 001–004 migrations.
--
-- Goals:
--   1. Martin (tile server) gets READ-ONLY access — it never writes.
--   2. The sync job (Firestore → Postgres) gets scoped DML access.
--   3. RLS is enabled on every table so that a leaked password or SQL
--      injection through Martin cannot mutate or delete data.
--
-- The original `martin` role was granted INSERT/UPDATE/DELETE in
-- 002_grant_martin.sql — we revoke those excess privileges here.
--
-- IMPORTANT: after running this migration, update docker-compose.yml
-- and deploy scripts to use the new role names.

-- ────────────────────────────────────────────────────────────────────
-- 1. Create least-privilege roles (idempotent)
-- ────────────────────────────────────────────────────────────────────
-- Use DO blocks so re-running the migration doesn't error on
-- "role already exists".

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'martin_ro') THEN
    CREATE ROLE martin_ro LOGIN;
  END IF;
END $$;
COMMENT ON ROLE martin_ro IS 'Read-only role for the Martin tile server.';

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'sync_writer') THEN
    CREATE ROLE sync_writer LOGIN;
  END IF;
END $$;
COMMENT ON ROLE sync_writer IS 'DML role for the Firestore→Postgres sync job.';

-- Passwords are set out-of-band via ALTER ROLE ... PASSWORD or via
-- Cloud SQL IAM auth. Do NOT hard-code them here.

-- ────────────────────────────────────────────────────────────────────
-- 2. Enable Row Level Security on all application tables
-- ────────────────────────────────────────────────────────────────────
ALTER TABLE risk_tiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE risk_tiles_low_zoom ENABLE ROW LEVEL SECURITY;
ALTER TABLE sync_state ENABLE ROW LEVEL SECURITY;

-- Force RLS even for table owners (superuser bypasses it regardless,
-- but this prevents accidentally granting ownership to an app role).
ALTER TABLE risk_tiles FORCE ROW LEVEL SECURITY;
ALTER TABLE risk_tiles_low_zoom FORCE ROW LEVEL SECURITY;
ALTER TABLE sync_state FORCE ROW LEVEL SECURITY;

-- ────────────────────────────────────────────────────────────────────
-- 3. martin_ro — read-only access to tile tables
-- ────────────────────────────────────────────────────────────────────
GRANT CONNECT ON DATABASE gis TO martin_ro;
GRANT USAGE ON SCHEMA public TO martin_ro;

-- SELECT only — no INSERT/UPDATE/DELETE
GRANT SELECT ON risk_tiles TO martin_ro;
GRANT SELECT ON risk_tiles_low_zoom TO martin_ro;

-- RLS policies: martin_ro can read all rows (tile data is public)
DROP POLICY IF EXISTS martin_ro_select_risk_tiles ON risk_tiles;
CREATE POLICY martin_ro_select_risk_tiles
  ON risk_tiles FOR SELECT TO martin_ro USING (true);

DROP POLICY IF EXISTS martin_ro_select_risk_tiles_lz ON risk_tiles_low_zoom;
CREATE POLICY martin_ro_select_risk_tiles_lz
  ON risk_tiles_low_zoom FOR SELECT TO martin_ro USING (true);

-- martin_ro has NO access to sync_state (it doesn't need it)

-- ────────────────────────────────────────────────────────────────────
-- 4. sync_writer — full DML on tile tables + sync state
-- ────────────────────────────────────────────────────────────────────
GRANT CONNECT ON DATABASE gis TO sync_writer;
GRANT USAGE ON SCHEMA public TO sync_writer;

GRANT SELECT, INSERT, UPDATE, DELETE ON risk_tiles TO sync_writer;
GRANT SELECT, INSERT, UPDATE, DELETE ON risk_tiles_low_zoom TO sync_writer;
GRANT SELECT, INSERT, UPDATE ON sync_state TO sync_writer;

-- Allow sync_writer to call the low-zoom refresh function
GRANT EXECUTE ON FUNCTION refresh_risk_tiles_low_zoom() TO sync_writer;

-- RLS policies: sync_writer can read/write all rows
DROP POLICY IF EXISTS sync_writer_all_risk_tiles ON risk_tiles;
CREATE POLICY sync_writer_all_risk_tiles
  ON risk_tiles FOR ALL TO sync_writer USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS sync_writer_all_risk_tiles_lz ON risk_tiles_low_zoom;
CREATE POLICY sync_writer_all_risk_tiles_lz
  ON risk_tiles_low_zoom FOR ALL TO sync_writer USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS sync_writer_all_sync_state ON sync_state;
CREATE POLICY sync_writer_all_sync_state
  ON sync_state FOR ALL TO sync_writer USING (true) WITH CHECK (true);

-- ────────────────────────────────────────────────────────────────────
-- 5. Revoke excess privileges from the legacy `martin` role
-- ────────────────────────────────────────────────────────────────────
-- The original 002_grant_martin.sql gave martin INSERT/UPDATE/DELETE
-- on risk_tiles. Martin only serves tiles — it should never write.
-- Keep SELECT so existing deployments don't break until they switch
-- to martin_ro.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'martin') THEN
    REVOKE INSERT, UPDATE, DELETE ON risk_tiles FROM martin;
    -- Add a permissive SELECT policy for backward compat
    -- (martin may still connect while teams migrate to martin_ro)
    BEGIN
      DROP POLICY IF EXISTS martin_legacy_select_risk_tiles ON risk_tiles;
      CREATE POLICY martin_legacy_select_risk_tiles
        ON risk_tiles FOR SELECT TO martin USING (true);
    EXCEPTION WHEN OTHERS THEN
      RAISE NOTICE 'Could not create legacy martin policy: %', SQLERRM;
    END;

    BEGIN
      DROP POLICY IF EXISTS martin_legacy_select_risk_tiles_lz ON risk_tiles_low_zoom;
      CREATE POLICY martin_legacy_select_risk_tiles_lz
        ON risk_tiles_low_zoom FOR SELECT TO martin USING (true);
    EXCEPTION WHEN OTHERS THEN
      RAISE NOTICE 'Could not create legacy martin low-zoom policy: %', SQLERRM;
    END;

    BEGIN
      DROP POLICY IF EXISTS martin_legacy_select_sync_state ON sync_state;
      CREATE POLICY martin_legacy_select_sync_state
        ON sync_state FOR SELECT TO martin USING (true);
    EXCEPTION WHEN OTHERS THEN
      RAISE NOTICE 'Could not create legacy sync_state policy: %', SQLERRM;
    END;
  END IF;
END $$;

-- ────────────────────────────────────────────────────────────────────
-- 6. Superuser bypass note
-- ────────────────────────────────────────────────────────────────────
-- The `postgres` superuser always bypasses RLS. This is by design —
-- admin migrations and ad-hoc queries run as superuser.
-- Application code (Martin, sync) must NEVER connect as superuser.
