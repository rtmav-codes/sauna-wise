-- Run once in an empty disposable PostgreSQL cluster as its administrator:
-- psql -X -d postgres -f supabase/tests/local.sql
\set ON_ERROR_STOP on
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
\ir policies.sql
