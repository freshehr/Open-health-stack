-- Database for the Unio federation gateway (unio.enabled=true). Mirrors the Unio
-- block in docker/ehrbase/init-db.sql.
-- ⚠ Init scripts only run on FIRST boot of an empty PVC. To enable Unio on an
-- existing cluster, run these statements by hand: see "Turning it on in a running cluster"
-- in the chart README.
CREATE USER unio WITH ENCRYPTED PASSWORD '__UNIO_DB_PASS__';
CREATE DATABASE unio OWNER unio;
GRANT ALL PRIVILEGES ON DATABASE unio TO unio;
ALTER ROLE unio SET search_path TO public;
