-- Ghost Revenue | PostgreSQL | Step 9.10
-- Run as ghost_owner in ghost_revenue with psql -X -v ON_ERROR_STOP=1 -f ...
-- The five schemas are created together. Existing data and owners are preserved.

BEGIN;

DO $guard$
BEGIN
    IF current_database() <> 'ghost_revenue' OR current_user <> 'ghost_owner' THEN
        RAISE EXCEPTION 'Expected ghost_revenue as ghost_owner, got % as %',
            current_database(), current_user;
    END IF;
END;
$guard$;

-- Inventory before this run. The count includes ordinary and partitioned tables.
SELECT current_database() AS database_name,
       n.nspname AS schema_name,
       count(c.oid) AS tables_before
FROM pg_catalog.pg_namespace AS n
LEFT JOIN pg_catalog.pg_class AS c
    ON c.relnamespace = n.oid AND c.relkind IN ('r', 'p')
WHERE n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'
GROUP BY n.nspname
ORDER BY n.nspname;

-- Original CSV data
CREATE SCHEMA IF NOT EXISTS raw AUTHORIZATION ghost_owner;
-- Typed and validated records
CREATE SCHEMA IF NOT EXISTS staging AUTHORIZATION ghost_owner;
-- Dimensions and facts
CREATE SCHEMA IF NOT EXISTS warehouse AUTHORIZATION ghost_owner;
-- Reporting tables and views
CREATE SCHEMA IF NOT EXISTS mart AUTHORIZATION ghost_owner;
-- Reconciliation checks and pipeline run history
CREATE SCHEMA IF NOT EXISTS audit AUTHORIZATION ghost_owner;

-- IF NOT EXISTS alone does not verify the owner of an existing schema.
DO $verify$
DECLARE
    owned_count integer;
BEGIN
    SELECT count(*) INTO owned_count
    FROM pg_catalog.pg_namespace
    WHERE nspname IN ('raw', 'staging', 'warehouse', 'mart', 'audit')
      AND nspowner = 'ghost_owner'::regrole;

    IF owned_count <> 5 THEN
        RAISE EXCEPTION 'Expected 5 schemas owned by ghost_owner, found %. Check schema ownership.', owned_count;
    END IF;
END;
$verify$;

SELECT current_database() AS database_name,
       nspname AS schema_name,
       pg_catalog.pg_get_userbyid(nspowner) AS schema_owner
FROM pg_catalog.pg_namespace
WHERE nspname IN ('raw', 'staging', 'warehouse', 'mart', 'audit')
ORDER BY nspname;

COMMIT;
