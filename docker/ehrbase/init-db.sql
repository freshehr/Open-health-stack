-- Runs inside the single shared Postgres (image ehrbase/ehrbase-v2-postgres),
-- mounted at /docker-entrypoint-initdb.d/zz-tenants.sql so it executes AFTER the
-- image's own ehrbase bootstrap (createdb.sql); scripts run in alphabetical order.
--
-- Purpose: carve out the HAPI and openFHIR databases alongside EHRbase's, so all
-- three services share ONE Postgres instance. Each gets its own database + owner
-- role, so their schemas never collide (both HAPI's JPA tables and openFHIR's
-- Flyway migrations target `public` inside their own database).
--
-- The instance must stay on the ehrbase vendor image: EHRbase needs the
-- extensions and role layout that image pre-provisions; HAPI and openFHIR are
-- schema-agnostic and just need an empty database to build into.
--
-- NOTE: this is a non-production topology — see the "Database topology" section
-- in README.md for why, and what production should do instead.

-- ── HAPI FHIR (JPA store) ───────────────────────────────────────────────────
CREATE DATABASE hapi;
CREATE USER hapi WITH ENCRYPTED PASSWORD 'hapi';
GRANT ALL PRIVILEGES ON DATABASE hapi TO hapi;
ALTER DATABASE hapi OWNER TO hapi;
ALTER ROLE hapi SET search_path TO public;

-- ── openFHIR engine (FHIRConnect mappings, contexts, insights) ──────────────
CREATE USER openfhir WITH ENCRYPTED PASSWORD 'openfhir';
CREATE DATABASE openfhir OWNER openfhir;
GRANT ALL PRIVILEGES ON DATABASE openfhir TO openfhir;
ALTER ROLE openfhir SET search_path TO public;

-- ── Unio (federation gateway registry + telemetry; FEDERATION=1 only) ────────
-- The federation databases are always created, even when the federation profile
-- is off: init scripts only run on an empty volume, so creating them up front
-- lets `make up FEDERATION=1` work on an existing one.
CREATE USER unio WITH ENCRYPTED PASSWORD 'unio';
CREATE DATABASE unio OWNER unio;
GRANT ALL PRIVILEGES ON DATABASE unio TO unio;
ALTER ROLE unio SET search_path TO public;

-- ── Idem (PIX manager: a patient's EHR per CDR; FEDERATION=1 only) ───────────
CREATE USER idem WITH ENCRYPTED PASSWORD 'idem';
CREATE DATABASE idem OWNER idem;
GRANT ALL PRIVILEGES ON DATABASE idem TO idem;
ALTER ROLE idem SET search_path TO public;

-- ── Idem of community 2 (BETTER=1 only), with the role of the first one ──────
CREATE DATABASE idem2 OWNER idem;
GRANT ALL PRIVILEGES ON DATABASE idem2 TO idem;

-- ── Better's CDR (third CDR; BETTER=1 only) ─────────────────────────────────
CREATE USER better WITH ENCRYPTED PASSWORD 'better';
CREATE DATABASE better OWNER better;
GRANT ALL PRIVILEGES ON DATABASE better TO better;
ALTER ROLE better SET search_path TO public;

-- ── ehrbase2 (second CDR; FEDERATION=1 only) ────────────────────────────────
-- Repeats what the vendor image's own createdb.sql does for `ehrbase`, reusing
-- the two roles it already created. Keep in step with that script when the
-- postgres image tag changes.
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
\c postgres

-- ── Keycloak (realm + session store) ────────────────────────────────────────
-- MUST stay the LAST database this script creates: the postgres healthcheck
-- greps for it to prove the whole init bootstrap finished (see compose file).
-- Changing this on an existing install needs a volume wipe: init scripts only
-- run on first boot (`docker compose down -v`, then re-run `make template`).
CREATE USER keycloak WITH ENCRYPTED PASSWORD 'keycloak';
CREATE DATABASE keycloak OWNER keycloak;
GRANT ALL PRIVILEGES ON DATABASE keycloak TO keycloak;
ALTER ROLE keycloak SET search_path TO public;
