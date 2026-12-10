-- Kids Rewards v3: accounts, families, invitations (see SPEC-accounts.md).
--
-- How data isolation works
-- ------------------------
-- * Every family-owned table gets a family_id. The caller's family comes from the signed-in
--   account only: kids_rewards._family() = auth.uid() -> members -> active family.
-- * The existing "business" functions (board, ticking, parent CRUD…) are SECURITY DEFINER.
--   Their owner becomes kids_rewards_api, a role WITHOUT bypassrls, so the RLS policies below
--   filter every row they read or write to the caller's family. Their bodies stay unchanged.
-- * New inserts get family_id from a column default (_family()), and composite foreign keys
--   (family_id, x_id) make it impossible to link rows of two different families.
-- * Account/family/invite/admin functions stay owned by postgres and filter explicitly.
-- * anon loses all access. Clients must be signed in (role authenticated).
--
-- Your existing data becomes one family ("Notre famille") that keeps the current PIN.
-- Link your account to it once with kids_rewards.bootstrap_owner(email, first_name) (see README).

-- ======================= new tables =======================

create type kids_rewards.family_status as enum ('active', 'disabled');
create type kids_rewards.invite_kind   as enum ('new_family', 'join_family');
create type kids_rewards.invite_status as enum ('pending', 'accepted', 'revoked'); -- "expired" = pending past expires_at

create table kids_rewards.families (
  id              uuid primary key default gen_random_uuid(),
  name            text not null check (char_length(btrim(name)) between 1 and 30),
  timezone        text not null default 'Europe/Brussels',
  status          kids_rewards.family_status not null default 'active',
  pin_hash        text,                                  -- null until the first parent chooses the PIN
  failed_attempts int  not null default 0,
  locked_until    timestamptz,
  created_at      timestamptz not null default now()
);

create table kids_rewards.members (
  user_id    uuid primary key references auth.users(id) on delete cascade,  -- one family per adult
  family_id  uuid not null references kids_rewards.families(id) on delete cascade,
  first_name text not null check (char_length(btrim(first_name)) between 1 and 30),
  created_at timestamptz not null default now()
);
create index members_family_id_idx on kids_rewards.members(family_id);

create table kids_rewards.invites (
  id          uuid primary key default gen_random_uuid(),
  email       text not null check (email = lower(btrim(email)) and email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  kind        kids_rewards.invite_kind not null,
  family_id   uuid references kids_rewards.families(id) on delete cascade, -- target family (join), or the created one (new, once accepted)
  invited_by  uuid references auth.users(id) on delete set null,
  status      kids_rewards.invite_status not null default 'pending',
  expires_at  timestamptz not null default now() + interval '7 days',
  created_at  timestamptz not null default now(),
  accepted_at timestamptz,
  check (kind = 'new_family' or family_id is not null)
);
create unique index invites_one_pending_per_email on kids_rewards.invites(email) where status = 'pending';
create index invites_family_id_idx on kids_rewards.invites(family_id);

create table kids_rewards.super_admins (
  user_id uuid primary key references auth.users(id) on delete cascade
);

-- The caller's family (null when signed out, not a member, or the family is disabled).
create function kids_rewards._family()
returns uuid language sql stable security definer
set search_path = kids_rewards, pg_temp as $$
  select m.family_id
    from members m join families f on f.id = m.family_id
   where m.user_id = auth.uid() and f.status = 'active'
$$;

create function kids_rewards._is_super_admin()
returns boolean language sql stable security definer
set search_path = kids_rewards, pg_temp as $$
  select exists (select 1 from super_admins where user_id = auth.uid())
$$;

-- ======================= existing data -> "Notre famille" =======================

insert into kids_rewards.families (name, timezone, pin_hash, failed_attempts, locked_until)
select 'Notre famille', coalesce(s.timezone, 'Europe/Brussels'), s.pin_hash, coalesce(s.failed_attempts, 0), s.locked_until
  from (select 1) one left join kids_rewards.app_settings s on true;
-- app_settings is no longer used (kept, never dropped: see SPEC-planning.md §10).

alter table kids_rewards.categories    add column family_id uuid references kids_rewards.families(id) on delete cascade;
alter table kids_rewards.kids          add column family_id uuid references kids_rewards.families(id) on delete cascade;
alter table kids_rewards.tasks         add column family_id uuid references kids_rewards.families(id) on delete cascade;
alter table kids_rewards.rewards       add column family_id uuid references kids_rewards.families(id) on delete cascade;
alter table kids_rewards.planned_items add column family_id uuid references kids_rewards.families(id) on delete cascade;
alter table kids_rewards.completions   add column family_id uuid references kids_rewards.families(id) on delete cascade;

update kids_rewards.categories    set family_id = (select id from kids_rewards.families);
update kids_rewards.kids          set family_id = (select id from kids_rewards.families);
update kids_rewards.tasks         set family_id = (select id from kids_rewards.families);
update kids_rewards.rewards       set family_id = (select id from kids_rewards.families);
update kids_rewards.planned_items set family_id = (select id from kids_rewards.families);
update kids_rewards.completions   set family_id = (select id from kids_rewards.families);

alter table kids_rewards.categories    alter column family_id set not null, alter column family_id set default kids_rewards._family();
alter table kids_rewards.kids          alter column family_id set not null, alter column family_id set default kids_rewards._family();
alter table kids_rewards.tasks         alter column family_id set not null, alter column family_id set default kids_rewards._family();
alter table kids_rewards.rewards       alter column family_id set not null, alter column family_id set default kids_rewards._family();
alter table kids_rewards.planned_items alter column family_id set not null, alter column family_id set default kids_rewards._family();
alter table kids_rewards.completions   alter column family_id set not null, alter column family_id set default kids_rewards._family();

-- Category names are unique per family now.
alter table kids_rewards.categories drop constraint categories_kind_name_key;
alter table kids_rewards.categories add constraint categories_family_kind_name_key unique (family_id, kind, name);

-- Composite keys: a row can only point to rows of its own family.
alter table kids_rewards.categories add constraint categories_family_id_id_key unique (family_id, id);
alter table kids_rewards.kids       add constraint kids_family_id_id_key       unique (family_id, id);
alter table kids_rewards.tasks      add constraint tasks_family_id_id_key      unique (family_id, id);

alter table kids_rewards.tasks drop constraint tasks_category_id_fkey;
alter table kids_rewards.tasks add constraint tasks_category_fkey
  foreign key (family_id, category_id) references kids_rewards.categories(family_id, id);
alter table kids_rewards.rewards drop constraint rewards_category_id_fkey;
alter table kids_rewards.rewards add constraint rewards_category_fkey
  foreign key (family_id, category_id) references kids_rewards.categories(family_id, id);

alter table kids_rewards.planned_items drop constraint planned_items_task_id_fkey, drop constraint planned_items_kid_id_fkey;
alter table kids_rewards.planned_items
  add constraint planned_items_task_fkey foreign key (family_id, task_id) references kids_rewards.tasks(family_id, id),
  add constraint planned_items_kid_fkey  foreign key (family_id, kid_id)  references kids_rewards.kids(family_id, id);
alter table kids_rewards.completions drop constraint completions_task_id_fkey, drop constraint completions_kid_id_fkey;
alter table kids_rewards.completions
  add constraint completions_task_fkey foreign key (family_id, task_id) references kids_rewards.tasks(family_id, id),
  add constraint completions_kid_fkey  foreign key (family_id, kid_id)  references kids_rewards.kids(family_id, id);

create index rewards_family_id_idx       on kids_rewards.rewards(family_id, category_id);
create index planned_items_family_id_idx on kids_rewards.planned_items(family_id, date);
create index completions_family_id_idx   on kids_rewards.completions(family_id, date);
create index planned_items_kid_idx       on kids_rewards.planned_items(family_id, kid_id);
create index completions_kid_idx         on kids_rewards.completions(family_id, kid_id);

-- ======================= the API role (RLS-bound function owner) =======================

do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'kids_rewards_api') then
    create role kids_rewards_api nologin noinherit;
  end if;
end $$;
grant kids_rewards_api to current_user;  -- lets the migration owner hand functions over to it

grant usage on schema kids_rewards to kids_rewards_api;
grant select, insert, update, delete
   on kids_rewards.categories, kids_rewards.kids, kids_rewards.tasks, kids_rewards.rewards,
      kids_rewards.planned_items, kids_rewards.completions
   to kids_rewards_api;
grant select on kids_rewards.families to kids_rewards_api;
grant all on kids_rewards.families, kids_rewards.members, kids_rewards.invites, kids_rewards.super_admins to service_role;

-- ======================= RLS =======================

alter table kids_rewards.families     enable row level security;
alter table kids_rewards.members      enable row level security;
alter table kids_rewards.invites      enable row level security;
alter table kids_rewards.super_admins enable row level security;
-- members / invites / super_admins: no policies, reached only through postgres-owned functions.

create policy "api: own family" on kids_rewards.families for select to kids_rewards_api
  using (id = (select kids_rewards._family()));

create policy "api: own family" on kids_rewards.categories for all to kids_rewards_api
  using (family_id = (select kids_rewards._family())) with check (family_id = (select kids_rewards._family()));
create policy "api: own family" on kids_rewards.kids for all to kids_rewards_api
  using (family_id = (select kids_rewards._family())) with check (family_id = (select kids_rewards._family()));
create policy "api: own family" on kids_rewards.tasks for all to kids_rewards_api
  using (family_id = (select kids_rewards._family())) with check (family_id = (select kids_rewards._family()));
create policy "api: own family" on kids_rewards.rewards for all to kids_rewards_api
  using (family_id = (select kids_rewards._family())) with check (family_id = (select kids_rewards._family()));
create policy "api: own family" on kids_rewards.planned_items for all to kids_rewards_api
  using (family_id = (select kids_rewards._family())) with check (family_id = (select kids_rewards._family()));
create policy "api: own family" on kids_rewards.completions for all to kids_rewards_api
  using (family_id = (select kids_rewards._family())) with check (family_id = (select kids_rewards._family()));

-- Direct reads by signed-in clients: own family only (anon: nothing).
drop policy "public read categories"    on kids_rewards.categories;
drop policy "public read active tasks"   on kids_rewards.tasks;
drop policy "public read active rewards" on kids_rewards.rewards;
drop policy "public read active kids"    on kids_rewards.kids;

create policy "family read categories" on kids_rewards.categories for select to authenticated
  using (family_id = (select kids_rewards._family()));
create policy "family read active tasks" on kids_rewards.tasks for select to authenticated
  using (family_id = (select kids_rewards._family()) and active and archived_at is null);
create policy "family read active rewards" on kids_rewards.rewards for select to authenticated
  using (family_id = (select kids_rewards._family()) and active);
create policy "family read active kids" on kids_rewards.kids for select to authenticated
  using (family_id = (select kids_rewards._family()) and active);

revoke all on kids_rewards.categories, kids_rewards.tasks, kids_rewards.rewards, kids_rewards.kids from anon;
