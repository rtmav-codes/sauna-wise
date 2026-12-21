#!/bin/sh
# Local only. Use the existing socket-only runner with a private local.sql entry
# point so the shared fixture stays unchanged, even during concurrent test runs.
set -eu
umask 077
cd "$(dirname "$0")/.."
work=$(mktemp -d tests/hosted-preflight.XXXXXXXX)
cleanup_preflight() {
  # The runner handles its own cluster, including safe shutdown on failure.
  rm -f "$work/local.sql" "$work/run-local.sh" "$work/results"
  rmdir "$work"
}
trap cleanup_preflight EXIT
trap 'exit 1' HUP INT TERM
cp supabase/tests/run-local.sh "$work/"
cat > "$work/local.sql" <<'SQL'
\set ON_ERROR_STOP on
set client_min_messages = warning;
\ir ../../supabase/tests/local.sql
\o results
-- A completed install must never be offered the first-run migration again.
begin read only;
\ir ../../supabase/checks/social_install.sql
rollback;

-- Simulate an empty project and exercise individual preconditions in isolation.
begin;
alter schema public rename to installed;
create schema public;
grant usage on schema public to authenticated;
\ir ../../supabase/checks/social_install.sql
alter schema sauna_private rename to installed_private;
\ir ../../supabase/checks/social_install.sql
savepoint fresh;
create view public.reports as select 1 as placeholder;
\ir ../../supabase/checks/social_install.sql
rollback to fresh;
create table public.unrelated (id integer);
create index posts_feed on public.unrelated(id);
\ir ../../supabase/checks/social_install.sql
rollback to fresh;
create type public.posts as enum ('unrelated');
\ir ../../supabase/checks/social_install.sql
rollback to fresh;
grant authenticated to anon;
\ir ../../supabase/checks/social_install.sql
rollback to fresh;
revoke usage on schema public from authenticated;
\ir ../../supabase/checks/social_install.sql
rollback to fresh;
revoke execute on function auth.uid() from public;
\ir ../../supabase/checks/social_install.sql
rollback to fresh;
alter table auth.users rename to original_users;
create table auth.users (id uuid);
\ir ../../supabase/checks/social_install.sql
rollback to fresh;
alter schema auth rename to missing_auth;
alter role anon bypassrls;
set local role authenticated;
\ir ../../supabase/checks/social_install.sql
rollback;

begin read only;
\ir ../../supabase/checks/social_preflight.sql
-- The fixture denies anon all app table access and use of the blocking helper.
set local role anon;
\ir ../../supabase/checks/social_preflight.sql
reset role;
set local search_path = pg_catalog;
\ir ../../supabase/checks/social_preflight.sql
rollback;

-- Exercise missing and excessive effective privileges, including column grants.
begin;
grant select (bio) on public.profiles to public;
grant insert (created_at) on public.comments to authenticated;
revoke delete on public.likes from authenticated;
grant usage on schema sauna_private to anon;
grant execute on function sauna_private.blocked(uuid) to public;
\ir ../../supabase/checks/social_preflight.sql
rollback;

begin;
alter table public.posts add column notes text;
alter table public.reports drop constraint reports_post_id_fkey;
alter table public.blocks disable row level security;
alter function sauna_private.blocked(uuid) security invoker;
alter policy own_journal on public.workouts using (true);
alter policy add_comment on public.comments with check (true);
alter policy own_follows on public.follows to public;
drop policy remove_like on public.likes;
create policy unexpected_policy on public.profiles for select using (true);
\ir ../../supabase/checks/social_preflight.sql
rollback;

begin;
drop table public.reports;
\ir ../../supabase/checks/social_preflight.sql
rollback;

begin;
alter table public.profiles alter column visibility set default 'public';
alter table public.comments alter column created_at drop default;
revoke insert (body) on public.comments from authenticated;
grant select on public.posts to authenticated with grant option;
alter role anon bypassrls;
\ir ../../supabase/checks/social_preflight.sql
rollback;

begin read only;
\ir ../../supabase/checks/social_preflight.sql
rollback;
SQL
sh "$work/run-local.sh" >/dev/null
diff -u - "$work/results" <<'EXPECTED'
STOP|existing_app_objects
STOP|existing_app_objects
READY|none
STOP|existing_app_objects
STOP|existing_app_objects
STOP|existing_app_objects
STOP|api_roles
STOP|authenticated.access
STOP|authenticated.access
STOP|auth.users
STOP|api_roles, auth.uid, auth.users, authenticated.access, create_access
PASS|none
PASS|none
PASS|none
FAIL|comments.authenticated, likes.authenticated, profiles.anon, sauna_private.anon, sauna_private.blocked
FAIL|blocks.rls, comments.policies, follows.policies, likes.policies, posts.schema, profiles.policies, reports.schema, sauna_private.blocked, workouts.policies
FAIL|reports.policies, reports.schema
FAIL|api_roles, comments.authenticated, comments.defaults, posts.authenticated, profiles.defaults
PASS|none
EXPECTED
echo 'PASS install readiness and hosted feed preflight on disposable PostgreSQL, including schema, grants and policy drift'
