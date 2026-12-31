-- Database for the second EHRbase (ehrbase2.enabled=true). Repeats what the vendor
-- image's own createdb.sql does for `ehrbase`, with the two roles that it created.
-- Mirrors the ehrbase2 block in docker/ehrbase/init-db.sql.
-- ⚠ Init scripts only run on FIRST boot of an empty PVC. To enable ehrbase2 on an
-- existing cluster, run this file by hand: see "Turning it on in a running cluster"
-- in the chart README.
\set db_user `echo "$EHRBASE_USER"`
\set db_user_admin `echo "$EHRBASE_USER_ADMIN"`
CREATE DATABASE ehrbase2 ENCODING 'UTF-8' LOCALE 'C' TEMPLATE template0;
GRANT ALL PRIVILEGES ON DATABASE ehrbase2 TO :db_user_admin;
GRANT ALL PRIVILEGES ON DATABASE ehrbase2 TO :db_user;
\c ehrbase2
CREATE COLLATION IF NOT EXISTS "en_US" (provider = icu, locale = 'en-US');
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
CREATE SCHEMA IF NOT EXISTS ehr AUTHORIZATION :db_user_admin;
GRANT USAGE ON SCHEMA ehr TO :db_user;
ALTER DEFAULT PRIVILEGES FOR USER :db_user_admin IN SCHEMA ehr GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO :db_user;
ALTER DEFAULT PRIVILEGES FOR USER :db_user_admin IN SCHEMA ehr GRANT SELECT ON SEQUENCES TO :db_user;
CREATE SCHEMA IF NOT EXISTS ext AUTHORIZATION :db_user_admin;
GRANT USAGE ON SCHEMA ext TO :db_user;
CREATE EXTENSION IF NOT EXISTS "uuid-ossp" SCHEMA ext;
ALTER DATABASE ehrbase2 SET search_path TO ext;
ALTER DATABASE ehrbase2 SET intervalstyle = 'iso_8601';
ALTER FUNCTION jsonb_path_query(jsonb,jsonpath,jsonb,boolean) ROWS 1;
