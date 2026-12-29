-- Ghost Revenue | PostgreSQL | Step 9.11
-- Run with psql -X -v ON_ERROR_STOP=1 -U ghost_owner -d ghost_revenue -f ...
-- Read-only. No grants, revocations, test tables or persistent changes.
-- Policy for the five project schemas: ghost_owner owns each and has
-- USAGE + CREATE. No blanket grants of either privilege to PUBLIC.
-- The built-in schema named public is listed for context only.

BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL search_path = pg_catalog;

SELECT current_database() AS database_name, current_user AS username,
       pg_get_userbyid(datdba) AS database_owner
FROM pg_database
WHERE datname = current_database();

DO $guard$
BEGIN
    IF current_database() <> 'ghost_revenue' OR current_user <> 'ghost_owner' THEN
        RAISE EXCEPTION 'Expected ghost_revenue as ghost_owner. Got % as %.',
            current_database(), current_user;
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_database
        WHERE datname = current_database() AND datdba = 'ghost_owner'::regrole
    ) THEN
        RAISE EXCEPTION 'Database owner should be ghost_owner. Check step 9.9.';
    END IF;
END;
$guard$;

-- Compare this inventory with the Schemas node in pgAdmin.
SELECT nspname AS schema_name, pg_get_userbyid(nspowner) AS schema_owner
FROM pg_namespace
WHERE nspname !~ '^pg_' AND nspname <> 'information_schema'
ORDER BY nspname;

-- LEFT JOIN keeps a row for a missing schema. PUBLIC means every role.
WITH expected(schema_name) AS (
    VALUES ('audit'), ('mart'), ('raw'), ('staging'), ('warehouse')
)
SELECT e.schema_name,
       coalesce(pg_get_userbyid(n.nspowner), 'MISSING') AS owner_name,
       has_schema_privilege(current_user, n.oid, 'USAGE') AS can_use,
       has_schema_privilege(current_user, n.oid, 'CREATE') AS can_create,
       has_schema_privilege('public', n.oid, 'USAGE') AS public_use,
       has_schema_privilege('public', n.oid, 'CREATE') AS public_create
FROM expected AS e
LEFT JOIN pg_namespace AS n ON n.nspname::text = e.schema_name
ORDER BY e.schema_name;

-- A failing check must also fail the command when ON_ERROR_STOP is set.
DO $verify$
DECLARE
    passed integer;
BEGIN
    SELECT count(*) INTO passed
    FROM pg_namespace
    WHERE nspname IN ('audit', 'mart', 'raw', 'staging', 'warehouse')
      AND nspowner = 'ghost_owner'::regrole
      AND has_schema_privilege(current_user, oid, 'USAGE')
      AND has_schema_privilege(current_user, oid, 'CREATE')
      AND NOT has_schema_privilege('public', oid, 'USAGE')
      AND NOT has_schema_privilege('public', oid, 'CREATE');

    IF passed <> 5 THEN
        RAISE EXCEPTION 'Schema privilege checks passed for %/5 schemas. Review the table above.', passed;
    END IF;
END;
$verify$;

COMMIT;
SELECT 'PASS 5/5' AS schema_privileges;
