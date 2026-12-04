-- Run as postgres superuser connected to maintenance DB `postgres`.
-- Allows app user to open sessions against database `gis`.

GRANT CONNECT ON DATABASE gis TO martin;
