from django.db import migrations

# Staging's Postgres is Supabase, which serves every table in `public` over an
# auto-generated REST API and grants its `anon`/`authenticated` roles full
# access by default. Django owns these tables and does its own authorization,
# so without this anyone holding the project's publishable key could read and
# write them (users, password-reset tokens, sessions) without touching our API.
#
# Django connects as the table owner, which RLS does not apply to (we never
# FORCE it), so no policies are needed: "RLS on, zero policies" means "nobody
# but the owner".
#
# Two layers on purpose: revoking the grants closes the access, and RLS keeps
# a table closed if a grant ever comes back (e.g. from the dashboard).
#
# Gated on the `anon` role: prod, CI and local Postgres are not Supabase and
# have no such API to close.
_IS_SUPABASE = "SELECT 1 FROM pg_roles WHERE rolname = 'anon'"

_LOCK_EXISTING = """
DO $$
DECLARE
    tbl record;
BEGIN
    FOR tbl IN
        SELECT c.oid::regclass AS name FROM pg_class c
        WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
    LOOP
        EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', tbl.name);
    END LOOP;
END $$;
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon, authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon, authenticated;
"""

# Tables from later migrations must not reopen the hole, and nobody would
# remember to add RLS by hand: Django's schema editor has no notion of it.
_LOCK_FUTURE = """
ALTER DEFAULT PRIVILEGES IN SCHEMA public
    REVOKE ALL ON TABLES FROM anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
    REVOKE ALL ON SEQUENCES FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.symbio_enable_rls() RETURNS event_trigger
LANGUAGE plpgsql SET search_path = '' AS $$
DECLARE
    obj record;
BEGIN
    FOR obj IN
        SELECT * FROM pg_catalog.pg_event_trigger_ddl_commands()
        WHERE object_type IN ('table', 'partitioned table')
          AND schema_name = 'public'
    LOOP
        EXECUTE pg_catalog.format(
            'ALTER TABLE %s ENABLE ROW LEVEL SECURITY', obj.object_identity
        );
    END LOOP;
END $$;

DROP EVENT TRIGGER IF EXISTS symbio_enable_rls;
CREATE EVENT TRIGGER symbio_enable_rls ON ddl_command_end
    WHEN TAG IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
    EXECUTE FUNCTION public.symbio_enable_rls();
"""

# Supabase's `postgres` role has `extensions` on its search_path, and the
# typeahead indexes reference their operator class by OID, so both the indexes
# and unqualified `gin_trgm_ops` keep working after the move.
_MOVE_PG_TRGM = """
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'extensions')
       AND EXISTS (
           SELECT 1 FROM pg_extension
           WHERE extname = 'pg_trgm' AND extnamespace = 'public'::regnamespace
       )
    THEN
        ALTER EXTENSION pg_trgm SET SCHEMA extensions;
    END IF;
END $$;
"""

_DROP_TRIGGER = """
DROP EVENT TRIGGER IF EXISTS symbio_enable_rls;
DROP FUNCTION IF EXISTS public.symbio_enable_rls();
"""


def _is_supabase(schema_editor):
    if schema_editor.connection.vendor != "postgresql":
        return False
    with schema_editor.connection.cursor() as cursor:
        cursor.execute(_IS_SUPABASE)
        return cursor.fetchone() is not None


def _lock_down(apps, schema_editor):
    if not _is_supabase(schema_editor):
        return
    # params=None: the SQL has literal % signs, which () would try to fill in.
    for sql in (_LOCK_EXISTING, _LOCK_FUTURE, _MOVE_PG_TRGM):
        schema_editor.execute(sql, params=None)


def _drop_trigger(apps, schema_editor):
    # Existing tables stay locked: undoing a migration must never republish
    # user data. Not gated on `anon` like the forward path: the trigger must go
    # even if that role was removed since.
    if schema_editor.connection.vendor == "postgresql":
        schema_editor.execute(_DROP_TRIGGER, params=None)


class Migration(migrations.Migration):
    dependencies = [
        ("accounts", "0007_user_accepted_policy_version_policyacceptance"),
        # Installs pg_trgm, which this moves out of `public`.
        ("foods", "0011_typeahead_trigram_indexes"),
    ]

    operations = [
        migrations.RunPython(_lock_down, _drop_trigger),
    ]
