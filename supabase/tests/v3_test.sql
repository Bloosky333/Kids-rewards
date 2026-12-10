-- Local test for v3: accounts, families, invitations, isolation, super admin.
-- Run on a fresh scratch DB after the stubs and all migrations (see supabase_stubs.sql).
-- Every check raises an exception on failure.
\set QUIET on
create or replace function pg_temp.check(cond boolean, label text) returns void language plpgsql as $$
begin
  if cond is distinct from true then raise exception 'FAILED: %', label; end if;
  raise notice 'ok  %', label;
end $$;
-- Signs in as a user (sets the JWT claims). p_auth_age: seconds since the password/link sign-in.
create or replace function pg_temp.login(p_user text, p_auth_age int default 3600) returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object(
    'sub', current_setting('t.' || p_user), 'role', 'authenticated',
    'amr', jsonb_build_array(jsonb_build_object('method', 'password',
             'timestamp', extract(epoch from now())::bigint - p_auth_age)))::text, false)
$$;
create or replace function pg_temp.ok(r jsonb) returns boolean language sql as $$ select (r ->> 'ok')::boolean $$;
create or replace function pg_temp.err(r jsonb) returns text language sql as $$ select r ->> 'error' $$;

-- ---------- accounts (created by Supabase Auth in real life) ----------
select set_config('t.owner', gen_random_uuid()::text, false), set_config('t.bob', gen_random_uuid()::text, false),
       set_config('t.carla', gen_random_uuid()::text, false), set_config('t.eve', gen_random_uuid()::text, false),
       set_config('t.dave', gen_random_uuid()::text, false), set_config('t.zoe', gen_random_uuid()::text, false);
insert into auth.users (id, email) values
  (current_setting('t.owner')::uuid, 'owner@example.test'), (current_setting('t.bob')::uuid, 'bob@example.test'),
  (current_setting('t.carla')::uuid, 'carla@example.test'), (current_setting('t.eve')::uuid, 'eve@example.test'),
  (current_setting('t.dave')::uuid, 'dave@example.test'),   (current_setting('t.zoe')::uuid, 'zoe@example.test');

select pg_temp.check((select count(*) from kids_rewards.families) = 1, 'migration created one family');
select pg_temp.check((select count(*) from kids_rewards.tasks where family_id is null) = 0, 'every task has a family');
select pg_temp.check(kids_rewards.bootstrap_owner('Owner@Example.test', 'Tianwei') like 'ok:%', 'bootstrap owner');
select set_config('t.famA', (select id::text from kids_rewards.families), false);

-- ---------- signed out ----------
set role anon;
do $$ begin
  perform kids_rewards.day_board();
  raise exception 'FAILED: anon can read the board';
exception when insufficient_privilege then raise notice 'ok  anon cannot call functions';
end $$;
do $$ begin
  perform 1 from kids_rewards.kids;
  raise exception 'FAILED: anon can read kids';
exception when insufficient_privilege then raise notice 'ok  anon cannot read tables';
end $$;
reset role;

-- ---------- owner: family A ----------
select pg_temp.login('owner');
set role authenticated;
select pg_temp.check(kids_rewards.my_status() ->> 'state' = 'ok', 'owner state ok');
select pg_temp.check((kids_rewards.my_status() ->> 'super_admin')::boolean, 'owner is super admin');
select pg_temp.check(kids_rewards.my_status() -> 'user' ->> 'first_name' = 'Tianwei', 'owner first name');
select pg_temp.check(pg_temp.ok(kids_rewards.setup_pin('1234')), 'owner sets family A PIN');
select set_config('t.lea', kids_rewards.upsert_kid('1234', null, 'Léa', '🦊', 'pink') -> 'data' ->> 'id', false);
select set_config('t.taskA', (select id::text from kids_rewards.tasks where name = 'Faire son lit'), false);
select set_config('t.catA', (select id::text from kids_rewards.categories where kind = 'task' and name = 'Maison'), false);
select pg_temp.check(pg_temp.ok(kids_rewards.complete_task(current_setting('t.lea')::uuid, current_setting('t.taskA')::uuid)), 'Léa ticks in family A');
select pg_temp.check(pg_temp.err(kids_rewards.create_invite('1234', 'not-an-email', 'new_family')) = 'invalid_email', 'invite: email validated');
select pg_temp.check(pg_temp.err(kids_rewards.create_invite('0000', 'bob@example.test', 'new_family')) = 'invalid_pin', 'invite needs the PIN');
select pg_temp.check(kids_rewards.create_invite('1234', ' Bob@Example.TEST ', 'new_family') -> 'data' ->> 'email' = 'bob@example.test', 'owner invites Bob (new family), email normalised');
select pg_temp.check((kids_rewards.create_invite('1234', 'bob@example.test', 'new_family') -> 'data' ->> 'user_exists')::boolean, 'same invite again just refreshes it');
reset role;
select pg_temp.check((select count(*) from kids_rewards.invites where email = 'bob@example.test' and status = 'pending') = 1, 'one pending invite per email');

-- ---------- uninvited account ----------
select pg_temp.login('eve');
set role authenticated;
select pg_temp.check(kids_rewards.my_status() ->> 'state' = 'no_family', 'uninvited: no_family');
select pg_temp.check(pg_temp.err(kids_rewards.accept_invite('Eve')) = 'no_invite', 'uninvited cannot accept');
select pg_temp.check(jsonb_array_length(kids_rewards.day_board() -> 'kids') = 0, 'uninvited sees no kids on the board');
select pg_temp.check((select count(*) from kids_rewards.categories) = 0, 'uninvited reads no categories');
select pg_temp.check(pg_temp.err(kids_rewards.setup_pin('1111')) = 'no_family', 'uninvited cannot set a PIN');
select pg_temp.check(pg_temp.err(kids_rewards.verify_pin('1234')) = 'no_family', 'uninvited cannot use family A PIN');
select pg_temp.check(pg_temp.err(kids_rewards.complete_task(current_setting('t.lea')::uuid, current_setting('t.taskA')::uuid)) = 'not_found', 'uninvited cannot tick');
reset role;

-- ---------- Bob accepts: new family B with the starter kit ----------
select pg_temp.login('bob');
set role authenticated;
select pg_temp.check(kids_rewards.my_status() ->> 'state' = 'invited', 'Bob: invited');
select pg_temp.check(kids_rewards.my_status() -> 'invite' ->> 'kind' = 'new_family', 'Bob: new family invite');
select pg_temp.check(pg_temp.err(kids_rewards.accept_invite('  ')) = 'invalid_input', 'first name required');
select pg_temp.check(kids_rewards.accept_invite('Bob') -> 'data' -> 'family' ->> 'name' = 'Famille de Bob', 'Bob accepts, default family name');
select pg_temp.check(pg_temp.err(kids_rewards.accept_invite('Bob')) = 'already_member', 'cannot accept twice');
select set_config('t.famB', kids_rewards.my_status() -> 'family' ->> 'id', false);
select pg_temp.check((select count(*) from kids_rewards.categories) = 8, 'starter kit: 8 categories');
select pg_temp.check((select count(*) from kids_rewards.tasks) = 5, 'starter kit: 5 tasks');
select pg_temp.check((select count(*) from kids_rewards.rewards) = 5, 'starter kit: 5 rewards');
select pg_temp.check((select count(*) from kids_rewards.kids) = 0, 'Bob does not see Léa');
select pg_temp.check(not (kids_rewards.pin_status() ->> 'is_set')::boolean, 'family B has no PIN yet');
select pg_temp.check(pg_temp.err(kids_rewards.verify_pin('1234')) = 'not_set', 'family A PIN does not open family B');
select pg_temp.check(pg_temp.ok(kids_rewards.setup_pin('9999')), 'Bob sets family B PIN');
select set_config('t.max', kids_rewards.upsert_kid('9999', null, 'Max', '🐻', 'blue') -> 'data' ->> 'id', false);
select set_config('t.taskB', (select id::text from kids_rewards.tasks where name = 'Faire son lit'), false);
select pg_temp.check(current_setting('t.taskB') <> current_setting('t.taskA'), 'family B has its own copy of the tasks');
select pg_temp.check(jsonb_array_length(kids_rewards.day_board() -> 'kids') = 1, 'board B: only Max');
select pg_temp.check(jsonb_array_length(kids_rewards.day_board() -> 'kids' -> 0 -> 'items') = 3, 'board B: Max has the 3 daily starter tasks');

-- cross-family attempts from family B
select pg_temp.check(pg_temp.err(kids_rewards.complete_task(current_setting('t.lea')::uuid, current_setting('t.taskA')::uuid)) = 'not_found', 'B cannot tick for Léa');
select pg_temp.check(pg_temp.err(kids_rewards.complete_task(current_setting('t.max')::uuid, current_setting('t.taskA')::uuid)) = 'not_found', 'B cannot tick an A task');
select pg_temp.check(pg_temp.err(kids_rewards.upsert_kid('9999', current_setting('t.lea')::uuid, 'Hack', '💀', 'pink')) = 'not_found', 'B cannot edit Léa');
select pg_temp.check(pg_temp.err(kids_rewards.set_completion('9999', current_setting('t.lea')::uuid, current_setting('t.taskB')::uuid, current_date, true)) = 'not_found', 'B cannot add a completion for Léa');
select pg_temp.check(pg_temp.err(kids_rewards.add_planned_items('9999', current_setting('t.taskA')::uuid, array[current_setting('t.max')::uuid], current_date, 'morning', null)) = 'not_found', 'B cannot plan an A task');
select pg_temp.check(pg_temp.err(kids_rewards.save_task('9999', null, 'X', '😀', 1, current_setting('t.catA')::uuid, true, null, null,
  'bonus', true, '{}', null, 'anytime', null, false)) = 'invalid_category', 'B cannot use an A category');
select pg_temp.check(pg_temp.err(kids_rewards.archive_task('9999', current_setting('t.taskA')::uuid)) = 'not_found', 'B cannot archive an A task');
select pg_temp.check(pg_temp.err(kids_rewards.delete_category('9999', current_setting('t.catA')::uuid)) = 'not_found', 'B cannot delete an A category');
select pg_temp.check(kids_rewards.week_plan(current_setting('t.lea')::uuid, current_date) -> 0 -> 'items' = '[]'::jsonb, 'B cannot read Léa''s week');
select kids_rewards.reorder_kids('9999', array[current_setting('t.lea')::uuid]);
select pg_temp.check(pg_temp.ok(kids_rewards.upsert_category('9999', null, 'task', 'Plage', '🏖️', 'sky')), 'B: own category');
select pg_temp.check(pg_temp.err(kids_rewards.upsert_category('9999', null, 'task', 'Maison', '🏠', 'sky')) = 'duplicate_name', 'names unique within a family');
do $$ begin
  insert into kids_rewards.kids (name, emoji, color) values ('hack', '💀', 'pink');
  raise exception 'FAILED: client insert kid';
exception when insufficient_privilege then raise notice 'ok  B cannot write tables directly';
end $$;
select pg_temp.check(pg_temp.err(kids_rewards.create_invite('9999', 'mallory@example.test', 'new_family')) = 'not_allowed', 'a parent cannot create families');
select pg_temp.check(pg_temp.err(kids_rewards.admin_overview('9999')) = 'not_allowed', 'a parent has no admin page');
select pg_temp.check(pg_temp.err(kids_rewards.create_invite('9999', 'owner@example.test', 'join_family')) = 'already_member', 'cannot invite someone who has a family');
select set_config('t.inv_carla', kids_rewards.create_invite('9999', 'carla@example.test', 'join_family') -> 'data' ->> 'id', false);
select pg_temp.check(jsonb_array_length(kids_rewards.family_overview('9999') -> 'data' -> 'invites') = 1, 'family tab lists the pending invite');
reset role;

-- family A is untouched
select pg_temp.check((select name from kids_rewards.kids where id = current_setting('t.lea')::uuid) = 'Léa', 'Léa unchanged');
select pg_temp.check((select sort_order from kids_rewards.kids where id = current_setting('t.lea')::uuid) = 0, 'Léa order unchanged');
select pg_temp.check((select count(*) from kids_rewards.completions where family_id = current_setting('t.famB')::uuid) = 0, 'no completion leaked into B');
select pg_temp.check((select count(*) from kids_rewards.categories where name = 'Plage') = 1, 'Plage only in B');

-- ---------- Carla joins family B ----------
select pg_temp.login('carla');
set role authenticated;
select pg_temp.check(kids_rewards.my_status() -> 'invite' ->> 'family_name' = 'Famille de Bob', 'Carla sees which family she joins');
select pg_temp.check(kids_rewards.accept_invite('Carla', 'ignored') -> 'data' -> 'family' ->> 'id' = current_setting('t.famB'), 'Carla joins family B');
select pg_temp.check((select count(*) from kids_rewards.kids) = 1, 'Carla sees Max');
select pg_temp.check(pg_temp.ok(kids_rewards.verify_pin('9999')), 'Carla shares the family PIN');
select pg_temp.check(jsonb_array_length(kids_rewards.family_overview('9999') -> 'data' -> 'parents') = 2, 'family B has 2 parents');
select pg_temp.check(jsonb_array_length(kids_rewards.family_overview('9999') -> 'data' -> 'invites') = 0, 'accepted invite no longer pending');
select pg_temp.check(pg_temp.ok(kids_rewards.update_family('9999', 'Les B', 'America/New_York')), 'rename family + time zone');
select pg_temp.check(pg_temp.err(kids_rewards.update_family('9999', 'Les B', 'Mars/Olympus')) = 'invalid_timezone', 'bad time zone refused');
select pg_temp.check(kids_rewards._today() = (now() at time zone 'America/New_York')::date, 'today follows the family time zone');
select pg_temp.check(pg_temp.ok(kids_rewards.update_my_name('9999', 'Carla B.')), 'change my first name');

-- forgotten PIN: needs a recent sign-in
select pg_temp.check(pg_temp.err(kids_rewards.reset_pin()) = 'reauth_needed', 'reset PIN refused with an old sign-in');
select pg_temp.login('carla', 30);
select pg_temp.check(pg_temp.ok(kids_rewards.reset_pin()), 'reset PIN right after signing in again');
select pg_temp.check(not (kids_rewards.pin_status() ->> 'is_set')::boolean, 'family B must choose a new PIN');
select pg_temp.check(pg_temp.ok(kids_rewards.setup_pin('4321')), 'family B new PIN');
reset role;

-- ---------- PIN lockout is per family ----------
select pg_temp.login('owner');
set role authenticated;
select kids_rewards.verify_pin('0000') from generate_series(1, 4);
select pg_temp.check(pg_temp.err(kids_rewards.verify_pin('0000')) = 'locked', 'family A locked after 5 wrong codes');
reset role;
select pg_temp.login('bob');
set role authenticated;
select pg_temp.check(pg_temp.ok(kids_rewards.verify_pin('4321')), 'family B not locked by A');
reset role;
update kids_rewards.families set locked_until = null, failed_attempts = 0;

-- ---------- invite rules: expiry, resend, conflicts ----------
select pg_temp.login('owner');
set role authenticated;
select set_config('t.inv_dave', kids_rewards.create_invite('1234', 'dave@example.test', 'new_family') -> 'data' ->> 'id', false);
reset role;
update kids_rewards.invites set expires_at = now() - interval '1 minute' where id = current_setting('t.inv_dave')::uuid;
select pg_temp.login('dave');
set role authenticated;
select pg_temp.check(kids_rewards.my_status() ->> 'state' = 'invite_expired', 'Dave: invite expired');
select pg_temp.check(pg_temp.err(kids_rewards.accept_invite('Dave')) = 'invite_expired', 'expired invite cannot be accepted');
select pg_temp.check(pg_temp.err(kids_rewards.resend_invite('4321', current_setting('t.inv_dave')::uuid)) = 'no_family', 'invitee cannot resend');
reset role;
select pg_temp.login('bob');
set role authenticated;
select pg_temp.check(pg_temp.err(kids_rewards.resend_invite('4321', current_setting('t.inv_dave')::uuid)) = 'not_found', 'a parent cannot resend another family''s invite');
select pg_temp.check(pg_temp.err(kids_rewards.revoke_invite('4321', current_setting('t.inv_dave')::uuid)) = 'not_found', 'a parent cannot cancel another family''s invite');
select pg_temp.check(pg_temp.ok(kids_rewards.create_invite('4321', 'zoe@example.test', 'join_family')), 'Bob invites Zoé');
reset role;
select pg_temp.login('carla');
set role authenticated;
select pg_temp.check(pg_temp.ok(kids_rewards.create_invite('4321', 'zoe@example.test', 'join_family')), 'Carla re-invites Zoé (same family: refresh)');
reset role;
select pg_temp.login('owner');
set role authenticated;
select pg_temp.check(pg_temp.ok(kids_rewards.resend_invite('1234', current_setting('t.inv_dave')::uuid)), 'super admin resends');
select pg_temp.check(pg_temp.ok(kids_rewards.create_invite('1234', 'zoe@example.test', 'new_family')), 'super admin replaces Zoé''s invite');
reset role;
select pg_temp.check((select count(*) from kids_rewards.invites where email = 'zoe@example.test' and status = 'revoked') = 1, 'old Zoé invite revoked');
select pg_temp.login('bob');
set role authenticated;
select pg_temp.check(pg_temp.err(kids_rewards.create_invite('4321', 'zoe@example.test', 'join_family')) = 'already_invited', 'a parent cannot steal a pending invite');
reset role;
select pg_temp.login('dave');
set role authenticated;
select pg_temp.check(kids_rewards.my_status() ->> 'state' = 'invited', 'Dave: invite valid again');
select pg_temp.check(pg_temp.ok(kids_rewards.accept_invite('Dave', 'Les D')), 'Dave creates family D');
reset role;

-- ---------- super admin ----------
select pg_temp.login('owner');
set role authenticated;
select pg_temp.check(pg_temp.err(kids_rewards.admin_overview('0000')) = 'invalid_pin', 'admin page needs the PIN');
select pg_temp.check(jsonb_array_length(kids_rewards.admin_overview('1234') -> 'data' -> 'families') = 3, 'admin sees 3 families');
select pg_temp.check((select (f ->> 'kid_count')::int from jsonb_array_elements(kids_rewards.admin_overview('1234') -> 'data' -> 'families') f where f ->> 'name' = 'Les B') = 1, 'admin sees kid counts');
select pg_temp.check(kids_rewards.admin_overview('1234')::text not like '%Max%', 'admin does not see kid names');
select pg_temp.check(jsonb_array_length(kids_rewards.admin_overview('1234') -> 'data' -> 'invites') >= 5, 'admin sees all invites');
select pg_temp.check(pg_temp.err(kids_rewards.admin_set_family_status('1234', current_setting('t.famA')::uuid, 'disabled')) = 'own_family', 'cannot disable own family');
select pg_temp.check(pg_temp.ok(kids_rewards.admin_set_family_status('1234', current_setting('t.famB')::uuid, 'disabled')), 'disable family B');
select pg_temp.check((select count(*) from kids_rewards.kids) = 1, 'admin still only reads own kids');
reset role;
select pg_temp.login('bob');
set role authenticated;
select pg_temp.check(kids_rewards.my_status() ->> 'state' = 'disabled', 'Bob: family disabled');
select pg_temp.check(jsonb_array_length(kids_rewards.day_board() -> 'kids') = 0, 'disabled family: empty board');
select pg_temp.check(pg_temp.err(kids_rewards.verify_pin('4321')) = 'no_family', 'disabled family: no parent mode');
reset role;
select pg_temp.login('owner');
set role authenticated;
select pg_temp.check(pg_temp.ok(kids_rewards.admin_set_family_status('1234', current_setting('t.famB')::uuid, 'active')), 're-enable family B');
select pg_temp.check(pg_temp.err(kids_rewards.admin_delete_family('1234', current_setting('t.famA')::uuid)) = 'own_family', 'cannot delete own family');
select pg_temp.check(jsonb_array_length(kids_rewards.admin_delete_family('1234', current_setting('t.famB')::uuid) -> 'data' -> 'user_ids') = 2, 'delete family B returns its 2 accounts');
reset role;
select pg_temp.check(not exists (select 1 from kids_rewards.kids where family_id = current_setting('t.famB')::uuid)
                 and not exists (select 1 from kids_rewards.tasks where family_id = current_setting('t.famB')::uuid)
                 and not exists (select 1 from kids_rewards.categories where family_id = current_setting('t.famB')::uuid)
                 and not exists (select 1 from kids_rewards.members where family_id = current_setting('t.famB')::uuid)
                 and not exists (select 1 from kids_rewards.invites where family_id = current_setting('t.famB')::uuid), 'family B data deleted');
select pg_temp.check((select count(*) from kids_rewards.completions where kid_id = current_setting('t.lea')::uuid) = 1, 'family A data intact');
select pg_temp.login('bob');
set role authenticated;
select pg_temp.check(kids_rewards.my_status() ->> 'state' = 'no_family', 'Bob: no family left');
reset role;
