-- Run after 001_schema.sql as superuser (postgres) on database gis.
-- (CONNECT on database gis is applied in 000_grant_connect.sql.)

GRANT USAGE ON SCHEMA public TO martin;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE risk_tiles TO martin;

-- After 003_indexes_and_aggregates.sql creates these, martin also needs SELECT
-- on the low-zoom aggregate (served as a separate Martin source) and on the
-- sync state table (read-only for diagnostic endpoints).
GRANT SELECT ON TABLE risk_tiles_low_zoom TO martin;
GRANT SELECT ON TABLE sync_state TO martin;
