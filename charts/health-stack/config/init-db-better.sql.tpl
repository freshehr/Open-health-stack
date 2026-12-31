-- Database for Better's CDR (better.enabled=true). Mirrors the Better block in
-- docker/ehrbase/init-db.sql.
-- ⚠ Init scripts only run on FIRST boot of an empty PVC. To enable Better on an
-- existing cluster, run these statements by hand: see "Turning it on in a running cluster"
-- in the chart README.
CREATE USER better WITH ENCRYPTED PASSWORD '__BETTER_DB_PASS__';
CREATE DATABASE better OWNER better;
GRANT ALL PRIVILEGES ON DATABASE better TO better;
ALTER ROLE better SET search_path TO public;
