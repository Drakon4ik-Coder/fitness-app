"""Assert Postgres serves the typeahead filter from its indexes (KAN-121).

The indexes in migration foods/0011 only help while the SQL Django generates
for `foods.typeahead.typeahead_match` matches their expression,
`UPPER("col"::text)`. Change the lookup (add unaccent, switch to a search
vector, a Django upgrade that renders icontains differently) and every test
still passes on SQLite while production quietly goes back to scanning the
whole catalog. CI runs this after migrating a real Postgres:

    python scripts/check_typeahead_indexes.py

Sequential scans are disabled for the check, so on the empty CI catalog the
planner picks an index whenever one can serve the filter at all.
"""

import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings.base")

import django  # noqa: E402

django.setup()

from django.db import connection, transaction  # noqa: E402

from foods.models import FoodItem  # noqa: E402
from foods.typeahead import typeahead_match  # noqa: E402

# Query -> indexes its plan must use (one per column of the OR).
_EXPECTED = {
    "pizza": ("foods_name_upper_trgm", "foods_brands_upper_trgm"),
    "pi": ("foods_name_upper_prefix", "foods_brands_upper_prefix"),
}


def _plan(query: str) -> str:
    sql, params = FoodItem.objects.filter(
        typeahead_match(query)
    ).query.sql_with_params()
    with transaction.atomic(), connection.cursor() as cursor:
        cursor.execute("SET LOCAL enable_seqscan = off")
        cursor.execute(f"EXPLAIN {sql}", params)
        return "\n".join(row[0] for row in cursor.fetchall())


def main() -> None:
    if connection.vendor != "postgresql":
        sys.exit("Needs Postgres: the indexes don't exist on SQLite.")
    failed = False
    for query, indexes in _EXPECTED.items():
        plan = _plan(query)
        missing = [name for name in indexes if name not in plan]
        print(
            f"q={query!r}: {'ok' if not missing else 'MISSING ' + ', '.join(missing)}"
        )
        if missing:
            failed = True
            print(plan)
    if failed:
        sys.exit(1)


if __name__ == "__main__":
    main()
