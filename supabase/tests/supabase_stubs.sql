-- Minimal stand-ins for what a Supabase project provides, so the migrations and tests
-- run on a plain local Postgres (16+). Never apply this to a real Supabase project.
--
--   createdb kr_test
--   psql -d kr_test -v ON_ERROR_STOP=1 -f supabase/tests/supabase_stubs.sql
--   for f in supabase/migrations/*.sql; do psql -d kr_test -v ON_ERROR_STOP=1 -f "$f"; done
--   psql -d kr_test -v ON_ERROR_STOP=1 -f supabase/tests/v2_test.sql
--   psql -d kr_test -v ON_ERROR_STOP=1 -f supabase/tests/v3_test.sql
--
-- (Use a fresh database for each test file: each one assumes the seeded state.)

do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
end $$;

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
grant usage on schema extensions to anon, authenticated, service_role;

create schema if not exists auth;
grant usage on schema auth to anon, authenticated, service_role;

create table if not exists auth.users (
  id              uuid primary key default gen_random_uuid(),
  email           text unique,
  created_at      timestamptz not null default now(),
  last_sign_in_at timestamptz
);

-- Supabase reads the JWT claims from this setting; tests set it with pg_temp.login().
create or replace function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb
$$;
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(auth.jwt() ->> 'sub', '')::uuid
$$;
create or replace function auth.email() returns text language sql stable as $$
  select auth.jwt() ->> 'email'
$$;
grant execute on function auth.jwt(), auth.uid(), auth.email() to anon, authenticated, service_role;
