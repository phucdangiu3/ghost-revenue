"""Read-only PostgreSQL check. Copy .env.example to .env before running."""
import sys
from pathlib import Path
import warnings
from getpass import GetPassWarning, getpass

try:
    import psycopg
except ImportError:
    sys.exit('Psycopg 3 unavailable. Run: python -m pip install "psycopg[binary]>=3.2,<4"')

try:
    from dotenv import dotenv_values
except ImportError:
    sys.exit("Run: python -m pip install python-dotenv")

ENV_FILE = Path(__file__).resolve().parents[1] / ".env"
SCHEMAS = ("audit", "mart", "raw", "staging", "warehouse")

# Match the database and schema checks in sql/postgresql/02_verify_schema_privileges.sql.
IDENTITY_SQL = """
SELECT current_database(), current_user, inet_server_port(),
       pg_get_userbyid(datdba), current_setting('server_version'),
       current_setting('transaction_read_only')
FROM pg_database
WHERE datname = current_database()
"""

PRIVILEGES_SQL = """
SELECT nspname, pg_get_userbyid(nspowner),
       has_schema_privilege(current_user, oid, 'USAGE'),
       has_schema_privilege(current_user, oid, 'CREATE'),
       has_schema_privilege('public', oid, 'USAGE'),
       has_schema_privilege('public', oid, 'CREATE')
FROM pg_namespace
WHERE nspname::text = ANY(%s::text[])
ORDER BY nspname
"""


def verify(conn, db, user, db_port):
    """Return a nonzero exit code if the connection or any privilege is unexpected."""
    conn.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
    conn.execute("SET LOCAL search_path = pg_catalog")
    row = conn.execute(IDENTITY_SQL).fetchone()
    if row is None:
        print("FAIL: database metadata unavailable.", file=sys.stderr)
        return 1

    database, username, port, owner, version, read_only = row
    print(f"PostgreSQL {version} | database={database} | user={username} | port={port}")
    print(f"Database owner={owner} | read_only={read_only}")
    if (database, username, port, owner, read_only) != (db, user, db_port, user, "on"):
        print("FAIL: unexpected database, account, port, owner or read-only mode.", file=sys.stderr)
        return 1

    rows = conn.execute(PRIVILEGES_SQL, (list(SCHEMAS),)).fetchall()
    actual = {name: tuple(values) for name, *values in rows}
    passed = 0
    for name in SCHEMAS:
        values = actual.get(name)
        if values == (user, True, True, False, False):
            print(f"[OK] {name}")
            passed += 1
        elif values is None:
            print(f"[FAIL] {name} missing")
        else:
            print(f"[FAIL] {name} (owner, usage, create, public_usage, public_create) = {values}")
    ok = passed == len(SCHEMAS)
    print(f"{'PASS' if ok else 'FAIL'} {passed}/{len(SCHEMAS)}")
    return 0 if ok else 1


def main():
    print(f"Psycopg {psycopg.__version__}")
    try:
        if not ENV_FILE.is_file():
            sys.exit("Missing .env in project root. Copy .env.example to .env.")
        config = dotenv_values(ENV_FILE, encoding="utf-8-sig", interpolate=False)
        host = config.get("DB_HOST")
        user = config.get("DB_USER")
        db = config.get("DB_NAME")
        if host not in ("127.0.0.1", "localhost", "::1"):
            sys.exit("DB_HOST must be a local address for this check.")
        if (db, user) != ("ghost_revenue", "ghost_owner"):
            sys.exit("Expected DB_NAME=ghost_revenue and DB_USER=ghost_owner.")
        try:
            port = int(config.get("DB_PORT") or "")
            if not 1 <= port <= 65535:
                raise ValueError
        except ValueError:
            sys.exit("DB_PORT must be between 1 and 65535.")
        print("Config loaded: .env")
        password = config.get("DB_PASSWORD")
        if not password:
            with warnings.catch_warnings():
                warnings.simplefilter("error", GetPassWarning)
                password = getpass(f"Password for {user}: ")
        if not password:
            sys.exit("No password entered.")
        with psycopg.connect(
            host=host, port=port, dbname=db, user=user,
            password=password, connect_timeout=5, application_name="ghost_revenue_check",
        ) as conn:
            return verify(conn, db, user, port)
    except (GetPassWarning, EOFError, KeyboardInterrupt):
        print("\nCancelled or hidden input unavailable. Use an interactive terminal.", file=sys.stderr)
        return 1
    except psycopg.Error as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
