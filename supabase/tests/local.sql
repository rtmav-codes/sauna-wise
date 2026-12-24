-- Only run via sh supabase/tests/run-local.sh in a disposable cluster.
\set ON_ERROR_STOP on
select current_setting('listen_addresses') <> '' or inet_server_addr() is not null
  or current_setting('unix_socket_directories') <> :'socket_dir' as unsafe \gset
\if :unsafe
  do $$ begin raise exception 'Refusing to create fixtures outside the disposable cluster'; end $$;
\endif
create role anon;
create role authenticated;
create schema auth;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true),'')::uuid
$$;
grant usage on schema auth to authenticated, anon;
alter default privileges in schema public grant all on tables to anon, authenticated;
\ir ../migrations/20261221000000_social.sql
\ir ../migrations/20261224000000_thermal_sync_and_rls.sql
\ir policies.sql
