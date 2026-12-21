-- Read-only check before the first install of 20261221000000_social.sql.
-- Verify the dashboard project separately. No Auth or application rows are read.
with checks(label, ok) as (
  select 'api_roles', count(*) = 2 and bool_and(not rolsuper and not rolbypassrls)
    from pg_catalog.pg_roles where rolname in ('anon', 'authenticated')
  union all
  select 'auth.users', exists (
    select from pg_catalog.pg_class c join pg_catalog.pg_attribute a on a.attrelid = c.oid
    where c.relnamespace = to_regnamespace('auth') and c.relname = 'users'
      and a.attname = 'id' and a.atttypid = 'uuid'::regtype and not a.attisdropped
      and has_table_privilege(c.oid, 'REFERENCES'))
  union all
  select 'auth.uid', exists (
    select from pg_catalog.pg_proc where pronamespace = to_regnamespace('auth')
      and proname = 'uid' and pronargs = 0 and prorettype = 'uuid'::regtype and not proretset)
  union all
  select 'create_access', has_database_privilege(current_database(), 'CREATE')
    and has_schema_privilege(to_regnamespace('public'), 'CREATE')
  union all
  select 'existing_app_objects', to_regnamespace('sauna_private') is null and not exists (
    select from pg_catalog.pg_class where relnamespace = to_regnamespace('public')
      and relname in ('profiles', 'workouts', 'posts', 'likes', 'comments', 'follows', 'blocks', 'reports'))
)
select case when count(*) = 0 then 'READY' else 'STOP' end as result,
  coalesce(string_agg(label, ', ' order by label collate "C"), 'none') as failed_checks
from checks where ok is not true;
