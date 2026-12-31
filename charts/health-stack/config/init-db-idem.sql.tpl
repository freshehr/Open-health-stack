-- Database for Idem, the PIX manager (idem.enabled=true). Mirrors the Idem block in
-- docker/ehrbase/init-db.sql.
-- ⚠ Init scripts only run on FIRST boot of an empty PVC. To enable Idem on an
-- existing cluster, run these statements by hand: see "Turning it on in a running cluster"
-- in the chart README.
CREATE USER idem WITH ENCRYPTED PASSWORD '__IDEM_DB_PASS__';
CREATE DATABASE idem OWNER idem;
GRANT ALL PRIVILEGES ON DATABASE idem TO idem;
ALTER ROLE idem SET search_path TO public;
