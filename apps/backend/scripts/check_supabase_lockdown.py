"""Assert Supabase's public API roles can't reach any Django table.

Migration accounts/0008 only acts where Supabase's `anon` role exists, so
neither the SQLite tests nor a plain Postgres would ever run its SQL. CI
creates Supabase's roles and default grants, migrates, then runs this:

    python scripts/check_supabase_lockdown.py
"""

import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings.base")

import django  # noqa: E402

django.setup()

from django.db import connection, transaction  # noqa: E402

_OPEN_TABLES = """
SELECT c.relname FROM pg_class c
WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
  AND (
    NOT c.relrowsecurity
    OR has_table_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, DELETE')
    OR has_table_privilege(
        'authenticated', c.oid, 'SELECT, INSERT, UPDATE, DELETE'
    )
  )
ORDER BY 1
"""


def main() -> None:
    if connection.vendor != "postgresql":
        sys.exit("Needs Postgres: RLS doesn't exist on SQLite.")
    with transaction.atomic(), connection.cursor() as cursor:
        # Stands in for a table that some later migration adds.
        cursor.execute("CREATE TABLE public.lockdown_probe (id serial PRIMARY KEY)")
        cursor.execute(_OPEN_TABLES)
        open_tables = [row[0] for row in cursor.fetchall()]
        cursor.execute(
            "SELECT extnamespace::regnamespace::text FROM pg_extension "
            "WHERE extname = 'pg_trgm'"
        )
        trgm_schema = cursor.fetchone()
        transaction.set_rollback(True)

    failed = False
    if open_tables:
        failed = True
        print(f"Open to Supabase's API roles: {', '.join(open_tables)}")
    if trgm_schema != ("extensions",):
        failed = True
        print(f"pg_trgm is in {trgm_schema}, expected extensions")
    if failed:
        sys.exit(1)
    print("ok: every public table, including new ones, is closed")


if __name__ == "__main__":
    main()
