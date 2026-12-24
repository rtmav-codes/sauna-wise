-- Run this one SELECT in the test project's SQL Editor after both social and thermal migrations.
-- Catalogs only. Never call the app's functions or return discovered names or definitions.
with
-- Columns in migration order. A trailing ? marks a nullable column.
expected(tbl, columns, pk, cascades, grants) as (values
  ('profiles', 'id uuid, username text?, name text, bio text, avatar text?, visibility text, unit text?, favorite integer, goal integer?, venue_presets jsonb, updated_at timestamp with time zone',
    'id', 'id>auth.users', 'SELECT,INSERT,UPDATE'),
  ('workouts', 'user_id uuid, date bigint, mode integer, ms bigint, splits jsonb, temps jsonb, notes text, session_id uuid?, venue_name text, humidity_pct integer?, manual_avg_bpm integer?, time_cap_minutes integer?, thermal_comfort integer?, mood_tag text, ending_modality text?, transition_lags jsonb, updated_at timestamp with time zone',
    'user_id, date', 'user_id>auth.users', 'SELECT,INSERT,UPDATE,DELETE'),
  ('posts', 'id uuid, user_id uuid, date bigint, mode integer, ms bigint, caption text, visibility text, photo text?, workout_date bigint?, venue_name text, temperature text, humidity_pct integer?',
    'id', 'user_id>public.profiles', 'SELECT,INSERT,UPDATE,DELETE'),
  ('likes', 'user_id uuid, post_id uuid',
    'user_id, post_id', 'user_id>public.profiles, post_id>public.posts', 'SELECT,INSERT,DELETE'),
  ('comments', 'id uuid, user_id uuid, post_id uuid, body text, created_at timestamp with time zone',
    'id', 'user_id>public.profiles, post_id>public.posts', 'SELECT,DELETE'),
  ('follows', 'user_id uuid, target_id uuid',
    'user_id, target_id', 'user_id>public.profiles, target_id>public.profiles', 'SELECT,INSERT,DELETE'),
  ('blocks', 'user_id uuid, target_id uuid',
    'user_id, target_id', 'user_id>public.profiles, target_id>public.profiles', 'SELECT,INSERT,DELETE'),
  ('reports', 'user_id uuid, post_id uuid',
    'user_id, post_id', 'user_id>public.profiles, post_id>public.posts', 'SELECT,INSERT,DELETE')
),
tables as (
  select e.*, c.oid as rel, c.relowner, c.relrowsecurity, c.relforcerowsecurity
  from expected e left join pg_catalog.pg_class c
    on c.relnamespace = to_regnamespace('public') and c.relname = e.tbl and c.relkind = 'r'
),
cols as (
  select a.attrelid, a.attnum, a.attname, a.attname || ' ' || format_type(a.atttypid, a.atttypmod)
    || case when a.attnotnull then '' else '?' end as definition
  from pg_catalog.pg_attribute a join tables t on t.rel = a.attrelid
  where a.attnum > 0 and not a.attisdropped
),
foreign_keys as (
  select k.conrelid,
    string_agg(src.attname || '>' || n.nspname || '.' || dest.relname, ', ' order by src.attnum) as targets,
    bool_and(k.convalidated and k.confdeltype = 'c' and cardinality(k.conkey) = 1 and ref.attname = 'id') as valid
  from pg_catalog.pg_constraint k
  join cols src on src.attrelid = k.conrelid and src.attnum = k.conkey[1]
  join pg_catalog.pg_class dest on dest.oid = k.confrelid
  join pg_catalog.pg_namespace n on n.oid = dest.relnamespace
  join pg_catalog.pg_attribute ref on ref.attrelid = k.confrelid and ref.attnum = k.confkey[1]
  where k.contype = 'f' group by k.conrelid
),
api as (
  select oid, rolname, rolsuper, rolbypassrls
  from pg_catalog.pg_roles where rolname in ('anon','authenticated')
),
-- Check effective privileges, including those inherited via other roles or PUBLIC.
permissions as (
  select t.tbl, t.rel, r.rolname, r.oid as actor, p.priv,
    r.rolname = 'authenticated' and p.priv = any(string_to_array(t.grants, ',')) as allowed
  from tables t cross join api r cross join (
    values ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE'), ('TRUNCATE'), ('REFERENCES'), ('TRIGGER')
    union all select 'MAINTAIN' where current_setting('server_version_num')::integer >= 170000
  ) p(priv)
  where t.rel is not null
),
-- Use the server's deparsed predicates so a same-name policy weakened to USING (true) fails.
-- Normalize only line wrapping and optional public qualification of the two subqueries.
actual_policies as (
  select tablename as tbl, policyname, cmd, roles, permissive,
    replace(regexp_replace(qual, '[[:space:]]+', ' ', 'g'), 'FROM public.', 'FROM ') as reading,
    replace(regexp_replace(with_check, '[[:space:]]+', ' ', 'g'), 'FROM public.', 'FROM ') as writing
  from pg_catalog.pg_policies where schemaname = 'public' and tablename in (select tbl from expected)
),
predicates as (
  select '(user_id = ( SELECT auth.uid() AS uid))' as own,
    '(id = ( SELECT auth.uid() AS uid))' as own_id,
    '(NOT sauna_private.blocked(user_id))' as visible,
    '(EXISTS ( SELECT FROM posts WHERE (posts.id = %s.post_id)))' as parent_post,
    regexp_replace($sql$(%s OR ((NOT sauna_private.blocked(%s))
      AND ((visibility = 'public'::text) OR ((visibility = 'followers'::text)
        AND (EXISTS ( SELECT 1 FROM follows f WHERE ((f.user_id = ( SELECT auth.uid() AS uid))
          AND (f.target_id = %s))))))))$sql$, '[[:space:]]+', ' ', 'g') as shared
),
policies as (
  select p.* from predicates cross join lateral (values
    ('profiles', 'profiles_select', 'SELECT', format(shared, own_id, 'id', 'profiles.id'), null),
    ('profiles', 'profiles_insert', 'INSERT', null, own_id),
    ('profiles', 'profiles_update', 'UPDATE', own_id, own_id),
    ('workouts', 'own_journal',     'ALL',    own, own),
    ('posts',    'posts_select',    'SELECT', format(shared, own, 'user_id', 'posts.user_id'), null),
    ('posts',    'posts_insert',    'INSERT', null, own),
    ('posts',    'posts_update',    'UPDATE', own, own),
    ('posts',    'posts_delete',    'DELETE', own, null),
    ('blocks',   'own_blocks',      'ALL',    own, own),
    ('follows',  'own_follows',     'ALL',    own, '(' || own || ' AND (NOT sauna_private.blocked(target_id)))'),
    ('likes',    'read_likes',      'SELECT', format('(%s AND %s)', visible, format(parent_post, 'likes')), null),
    ('likes',    'add_like',        'INSERT', null, format('(%s AND %s)', own, format(parent_post, 'likes'))),
    ('likes',    'remove_like',     'DELETE', own, null),
    ('comments', 'read_comments',   'SELECT', format('(%s AND %s)', visible, format(parent_post, 'comments')), null),
    ('comments', 'add_comment',     'INSERT', null, format('(%s AND %s)', own, format(parent_post, 'comments'))),
    ('comments', 'remove_comment',  'DELETE', own, null),
    ('reports',  'own_reports',     'ALL',    own, '(' || own ||
      ' AND (EXISTS ( SELECT FROM posts WHERE ((posts.id = reports.post_id) AND (posts.user_id <> ( SELECT auth.uid() AS uid))))))')
  ) p(tbl, policyname, cmd, reading, writing)
),
checks(label, ok) as (
  select 'api_roles', count(*) = 2 and bool_and(not rolsuper and not rolbypassrls) from api
  union all
  select 'authenticated.access',
    has_schema_privilege(oid, to_regnamespace('public'), 'USAGE')
    and has_schema_privilege(oid, to_regnamespace('auth'), 'USAGE')
    and has_function_privilege(oid, to_regprocedure('auth.uid()'), 'EXECUTE')
    from api where rolname = 'authenticated'
  union all
  select 'sauna_private.' || rolname,
    has_schema_privilege(oid, to_regnamespace('sauna_private'), 'USAGE') = (rolname = 'authenticated')
    and not has_schema_privilege(oid, to_regnamespace('sauna_private'), 'CREATE,USAGE WITH GRANT OPTION')
    from api
  union all
  select 'sauna_private.blocked', count(*) = 1 and bool_and(
    p.pronargs = 1 and p.proargtypes[0] = 'uuid'::regtype and p.prorettype = 'boolean'::regtype and not p.proretset
    and p.prokind = 'f' and l.lanname = 'sql' and p.provolatile = 's' and p.prosecdef
    and p.proowner = (select relowner from tables where tbl = 'blocks')
    and p.proconfig = array['search_path=""']
    and trim(regexp_replace(p.prosrc, '[[:space:]]+', ' ', 'g')) =
      'select exists ( select from public.blocks b where (b.user_id = auth.uid() and b.target_id = other_user)' ||
      ' or (b.target_id = auth.uid() and b.user_id = other_user) )'
    and (select bool_and(has_function_privilege(r.oid, p.oid, 'EXECUTE') = (r.rolname = 'authenticated')
      and not has_function_privilege(r.oid, p.oid, 'EXECUTE WITH GRANT OPTION')) from api r))
    from pg_catalog.pg_proc p join pg_catalog.pg_language l on l.oid = p.prolang
    where p.pronamespace = to_regnamespace('sauna_private') and p.proname = 'blocked'
  union all
  select t.tbl || '.schema', t.rel is not null
    and (select string_agg(definition, ', ' order by attnum) from cols where attrelid = t.rel) = t.columns
    and (select pg_get_constraintdef(oid) from pg_catalog.pg_constraint
      where conrelid = t.rel and contype = 'p') = 'PRIMARY KEY (' || t.pk || ')'
    and f.valid and f.targets = t.cascades
    from tables t left join foreign_keys f on f.conrelid = t.rel
  union all
  -- A new profile defaults to private. The feed sends only the comment body and two references.
  select t.tbl || '.defaults', bool_and(pg_get_expr(d.adbin, d.adrelid) is not distinct from v.expr)
    from (values ('profiles', 'visibility', '''private''::text'),
                 ('comments', 'id', 'gen_random_uuid()'),
                 ('comments', 'created_at', 'now()')) v(tbl, col, expr)
    join tables t on t.tbl = v.tbl and t.rel is not null
    left join cols c on c.attrelid = t.rel and c.attname = v.col
    left join pg_catalog.pg_attrdef d on d.adrelid = c.attrelid and d.adnum = c.attnum
    group by t.tbl
  union all
  select tbl || '.rls', relrowsecurity and not relforcerowsecurity
    and not exists (select from api where pg_has_role(oid, relowner, 'USAGE'))
    from tables where rel is not null
  union all
  select tbl || '.' || rolname, bool_and(
    has_table_privilege(actor, rel, priv) = allowed
    and not has_table_privilege(actor, rel, priv || ' WITH GRANT OPTION')
    and case when priv in ('SELECT','INSERT','UPDATE','REFERENCES') then not exists (
      select from cols where attrelid = rel and (
        has_column_privilege(actor, rel, attnum, priv) is distinct from
          (allowed or (tbl = 'comments' and rolname = 'authenticated' and priv = 'INSERT'
            and attname in ('id','user_id','post_id','body')))
        or has_column_privilege(actor, rel, attnum, priv || ' WITH GRANT OPTION'))
    ) else true end)
    from permissions group by tbl, rolname
  union all
  select tbl || '.policies', bool_and(
    a.cmd is not distinct from e.cmd and a.roles = array['authenticated']::name[]
    and a.permissive = 'PERMISSIVE' and a.reading is not distinct from e.reading
    and a.writing is not distinct from e.writing)
    from policies e full join actual_policies a using (tbl, policyname) group by tbl
)
select case when count(*) = 0 then 'PASS' else 'FAIL' end as result,
  coalesce(string_agg(label, ', ' order by label collate "C"), 'none') as failed_checks
from checks where ok is not true;
