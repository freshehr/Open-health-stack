-- Moves what HAPI holds outside of any tenant into the tenant of organisation A.
--
-- Without federation HAPI has no tenants. When it gets them, the patients it already has belong to
-- none, and no address shows them. HAPI has no operation to move them and keep their ids, which
-- EHRbase and stored Bundles refer to. So this sets the tenant (HAPI's `partition_id`), on each
-- resource and everything HAPI indexes for it. What was written to /fhir/DEFAULT stays there.
--
-- Run it on the database `hapi` when the tenants exist, and restart HAPI after it. Running it again
-- does no harm. It leaves the resource types alone that HAPI doesn't allow in a tenant, such as
-- StructureDefinition; the stack stores none of those.
\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE
  org_a CONSTANT integer := 1;  -- the id in HAPI_TENANTS (Makefile) and templates/hapi.yaml
  t record;
  n bigint;
BEGIN
  IF NOT EXISTS (SELECT FROM hfj_partition WHERE part_id = org_a AND part_name = 'org-a') THEN
    RAISE EXCEPTION 'HAPI has no tenant org-a with id %', org_a;
  END IF;

  CREATE TEMP TABLE moved ON COMMIT DROP AS
    SELECT res_id FROM hfj_resource WHERE partition_id IS NULL AND res_type NOT IN (
      'CapabilityStatement', 'CodeSystem', 'CompartmentDefinition', 'ConceptMap', 'Library', 'NamingSystem',
      'OperationDefinition', 'Questionnaire', 'SearchParameter', 'StructureDefinition', 'StructureMap',
      'Subscription', 'ValueSet');

  FOR t IN
    SELECT p.table_name, m.partition_column, m.id_column
    FROM (VALUES ('partition_id', 'res_id'), ('partition_id', 'resource_pid'), ('partition_id', 'res_pid'),
                 ('partition_id', 'src_resource_id'),
                 ('target_res_partition_id', 'target_resource_id')) m (partition_column, id_column)
    JOIN information_schema.columns p ON p.column_name = m.partition_column
    JOIN information_schema.columns i ON i.column_name = m.id_column
      AND i.table_schema = p.table_schema AND i.table_name = p.table_name
    WHERE p.table_schema = 'public' AND p.table_name LIKE 'hfj\_%'
  LOOP
    EXECUTE format('UPDATE %I SET %I = $1 WHERE %I IS NULL AND %I IN (SELECT res_id FROM moved)',
      t.table_name, t.partition_column, t.partition_column, t.id_column) USING org_a;
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n > 0 THEN RAISE NOTICE '% rows of %', n, t.table_name; END IF;
  END LOOP;
END $$;
COMMIT;
