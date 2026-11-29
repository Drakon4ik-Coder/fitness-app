"""The food typeahead's name/brands match (KAN-121).

Shared by the view and by scripts/check_typeahead_indexes.py, which asserts
in CI that Postgres serves this exact filter from the indexes in migration
foods/0011. Change the lookups here and that check tells you whether the
indexes still apply.
"""

from django.db.models import Q

# pg_trgm indexes are built from 3-character chunks, and a pattern shorter
# than that contains none, so the GIN index can't narrow a 1–2 character
# substring search and Postgres scans the whole catalog. Shorter queries
# match the start of the name or brand instead, which a btree can serve.
MIN_SUBSTRING_QUERY = 3


def typeahead_match(query: str) -> Q:
    """Name-or-brand filter for a non-empty, stripped [query].

    3+ characters: substring anywhere (`UPPER(col) LIKE UPPER('%q%')`, served
    by the GIN trigram indexes). Shorter: prefix (`LIKE UPPER('q%')`, served by
    the btree text_pattern_ops indexes). Either way the left side is exactly
    the `UPPER("col"::text)` expression the indexes are built on.
    """
    lookup = "icontains" if len(query) >= MIN_SUBSTRING_QUERY else "istartswith"
    return Q(**{f"name__{lookup}": query}) | Q(**{f"brands__{lookup}": query})
