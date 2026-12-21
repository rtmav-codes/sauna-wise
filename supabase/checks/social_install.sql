-- Read-only check before the first install of 20261221000000_social.sql.
-- Confirm the dashboard project is mqkpbgpjmdvhooxtstqz separately.
-- Only PostgreSQL catalogs are read. No Auth or application rows are accessed.
with api as (
  select oid, rolname, rolsuper, rolbypassrls from pg_catalog.pg_roles
    where rolname in ('anon', 'authenticated')
),
uid as (
  select oid from pg_catalog.pg_proc where pronamespace = to_regnamespace('auth')
    and proname = 'uid' and prokind = 'f' and pronargs = 0 and prorettype = 'uuid'::regtype and not proretset
),
app_tables(tbl) as (values
  ('profiles'), ('workouts'), ('posts'), ('likes'), ('comments'), ('follows'), ('blocks'), ('reports')
),
checks(label, ok) as (
  select 'api_roles', count(*) = 2 and bool_and(not rolsuper and not rolbypassrls
      and not pg_has_role(oid, current_user, 'USAGE'))
    and not exists (select from api a, api b where a.rolname = 'anon' and b.rolname = 'authenticated'
      and pg_has_role(a.oid, b.oid, 'USAGE')) from api
  union all
  select 'authenticated.access', exists (
    select from api a, uid f where a.rolname = 'authenticated'
      and has_schema_privilege(a.oid, to_regnamespace('public'), 'USAGE')
      and has_schema_privilege(a.oid, to_regnamespace('auth'), 'USAGE')
      and has_function_privilege(a.oid, f.oid, 'EXECUTE'))
  union all
  -- The migration references auth.users without specifying a target column.
  select 'auth.users', exists (
    select from pg_catalog.pg_class c join pg_catalog.pg_attribute a on a.attrelid = c.oid
    join pg_catalog.pg_constraint k on k.conrelid = c.oid and k.contype = 'p'
    where c.relnamespace = to_regnamespace('auth') and c.relname = 'users'
      and a.attname = 'id' and a.atttypid = 'uuid'::regtype and not a.attisdropped
      and k.conkey = array[a.attnum] and not k.condeferrable
      and has_column_privilege(c.oid, a.attnum, 'REFERENCES'))
  union all
  select 'auth.uid', exists (select from uid where has_function_privilege(oid, 'EXECUTE'))
  union all
  select 'create_access', has_database_privilege(current_database(), 'CREATE')
    and has_schema_privilege(to_regnamespace('public'), 'CREATE')
    and has_schema_privilege(to_regnamespace('public'), 'USAGE')
    and has_schema_privilege(to_regnamespace('auth'), 'USAGE')
  union all
  -- CREATE TABLE needs a free type name as well as a free relation name.
  -- The migration also explicitly names its secondary indexes.
  select 'existing_app_objects', to_regnamespace('sauna_private') is null
    and not exists (select from pg_catalog.pg_type where typnamespace = to_regnamespace('public')
      and typname in (select tbl from app_tables))
    and not exists (select from pg_catalog.pg_class where relnamespace = to_regnamespace('public')
      and (relname in (select tbl from app_tables) or relname in (
        'profiles_handle', 'posts_feed', 'posts_author', 'likes_post', 'comments_post',
        'comments_author', 'follows_target', 'blocks_target', 'reports_post')))
)
select case when count(*) = 0 then 'READY' else 'STOP' end as result,
  coalesce(string_agg(label, ', ' order by label collate "C"), 'none') as failed_checks
from checks where ok is not true;
