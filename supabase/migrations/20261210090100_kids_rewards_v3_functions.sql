-- Kids Rewards v3: functions for families, accounts, invitations and the super admin.
-- Read the header of 20261210090000_kids_rewards_v3_families.sql first.
--
-- Error codes returned as {ok:false, error}:
--   no_family, not_allowed, invalid_email, already_member, already_invited, no_invite,
--   invite_expired, invalid_invite, reauth_needed, own_family, invalid_timezone (+ the v1/v2 codes).

-- ======================= per-family PIN =======================

create or replace function kids_rewards._check_pin(p_pin text)
returns text language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare v_fam uuid := _family(); f families%rowtype;
begin
  if v_fam is null then return 'no_family'; end if;
  select * into f from families where id = v_fam for update;
  if f.pin_hash is null then return 'not_set'; end if;
  if f.locked_until is not null and f.locked_until > now() then return 'locked'; end if;

  if p_pin is not null and crypt(p_pin, f.pin_hash) = f.pin_hash then
    update families set failed_attempts = 0, locked_until = null where id = v_fam;
    return 'ok';
  end if;

  if f.failed_attempts + 1 >= 5 then
    update families set failed_attempts = 0, locked_until = now() + interval '1 minute' where id = v_fam;
    return 'locked';
  end if;
  update families set failed_attempts = f.failed_attempts + 1, locked_until = null where id = v_fam;
  return 'invalid_pin';
end $$;

create or replace function kids_rewards._fail(p_error text, p_extra jsonb default '{}')
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare v_until timestamptz;
begin
  if p_error = 'locked' then
    select locked_until into v_until from families where id = _family();
    p_extra := p_extra || jsonb_build_object('retry_after',
      greatest(1, ceil(extract(epoch from (coalesce(v_until, now()) - now()))))::int);
  end if;
  return jsonb_build_object('ok', false, 'error', p_error) || p_extra;
end $$;

create or replace function kids_rewards.pin_status()
returns jsonb language sql security definer stable
set search_path = kids_rewards, extensions, pg_temp as $$
  select jsonb_build_object('is_set', coalesce((select pin_hash is not null from families where id = _family()), false))
$$;

create or replace function kids_rewards.setup_pin(p_new text)
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare v_fam uuid := _family(); v_rows int;
begin
  if v_fam is null then return _fail('no_family'); end if;
  if p_new is null or p_new !~ '^[0-9]{4}$' then return _fail('invalid_format'); end if;
  update families set pin_hash = crypt(p_new, gen_salt('bf')), failed_attempts = 0, locked_until = null
   where id = v_fam and pin_hash is null;
  get diagnostics v_rows = row_count;
  if v_rows = 0 then return _fail('already_set'); end if;
  return _ok();
end $$;

create or replace function kids_rewards.change_pin(p_pin text, p_new text)
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare st text := _check_pin(p_pin);
begin
  if st <> 'ok' then return _fail(st); end if;
  if p_new is null or p_new !~ '^[0-9]{4}$' then return _fail('invalid_format'); end if;
  update families set pin_hash = crypt(p_new, gen_salt('bf')), failed_attempts = 0, locked_until = null
   where id = _family();
  return _ok();
end $$;

-- Forgotten PIN: allowed only right after the parent proved who they are (password or email
-- link in the last 5 minutes, read from the session's JWT "amr" claim). Then the app shows the
-- "choose your PIN" screen. Replaces the old SQL-editor reset.
drop function kids_rewards.reset_pin();
create function kids_rewards.reset_pin()
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare v_fam uuid := _family(); v_auth_at bigint;
begin
  if v_fam is null then return _fail('no_family'); end if;
  select max((a ->> 'timestamp')::bigint) into v_auth_at
    from jsonb_array_elements(coalesce(auth.jwt() -> 'amr', '[]'::jsonb)) a
   where jsonb_typeof(a) = 'object';
  if v_auth_at is null or v_auth_at < extract(epoch from now()) - 300 then
    return _fail('reauth_needed');
  end if;
  update families set pin_hash = null, failed_attempts = 0, locked_until = null where id = v_fam;
  return _ok();
end $$;

-- "Today" in the family's time zone.
create or replace function kids_rewards._today()
returns date language sql stable security definer
set search_path = kids_rewards, extensions, pg_temp as $$
  select (now() at time zone coalesce((select timezone from families where id = _family()), 'Europe/Brussels'))::date
$$;

-- ======================= starter kit =======================

create function kids_rewards._seed_family(p_family uuid)
returns void language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
begin
  insert into categories (family_id, kind, name, emoji, color, sort_order) values
    (p_family, 'task',   'Maison',      '🏠', 'blue',     0),
    (p_family, 'task',   'École',       '🎒', 'yellow',   1),
    (p_family, 'task',   'Hygiène',     '🧼', 'mint',     2),
    (p_family, 'task',   'Gentillesse', '💛', 'pink',     3),
    (p_family, 'reward', 'Écran',       '📺', 'lavender', 0),
    (p_family, 'reward', 'Friandise',   '🍭', 'peach',    1),
    (p_family, 'reward', 'Sortie',      '🎡', 'mint',     2),
    (p_family, 'reward', 'Jouet',       '🧸', 'yellow',   3);

  insert into tasks (family_id, name, emoji, points, category_id, kind, days, slot, frequency)
  select p_family, t.name, t.emoji, t.points, c.id, t.kind::task_kind,
         case when t.kind = 'planned' then array[1,2,3,4,5,6,7]::smallint[] end, t.slot::slot, 'anytime'
    from (values
      ('Faire son lit',             '🛏️', 2, 'Maison',      'planned', 'morning'),
      ('Se brosser les dents',      '🦷', 1, 'Hygiène',     'planned', 'evening'),
      ('Lire 15 minutes',           '📚', 3, 'École',       'planned', 'afternoon'),
      ('Mettre la table',           '🍽️', 3, 'Maison',      'bonus',   'anytime'),
      ('Aider sans qu''on demande', '🤝', 2, 'Gentillesse', 'bonus',   'anytime')
    ) as t(name, emoji, points, cat, kind, slot)
    join categories c on c.family_id = p_family and c.kind = 'task' and c.name = t.cat;

  insert into rewards (family_id, name, emoji, cost, category_id)
  select p_family, r.name, r.emoji, r.cost, c.id
    from (values
      ('30 min de tablette',            '📱', 10,  'Écran'),
      ('Choisir le film du soir',       '🎬', 20,  'Écran'),
      ('Une glace',                     '🍦', 15,  'Friandise'),
      ('Sortie au parc d''attractions', '🎠', 200, 'Sortie'),
      ('Petit jouet surprise',          '🎁', 50,  'Jouet')
    ) as r(name, emoji, cost, cat)
    join categories c on c.family_id = p_family and c.kind = 'reward' and c.name = r.cat;
end $$;

-- ======================= account status & invites =======================

-- What the app should show for the signed-in account.
-- state: ok | disabled | invited | invite_expired | no_family
create function kids_rewards.my_status()
returns jsonb language plpgsql stable security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare
  v_uid uuid := auth.uid();
  v_email text;
  m members%rowtype;
  f families%rowtype;
  i invites%rowtype;
  v_state text;
begin
  if v_uid is null then return jsonb_build_object('state', 'signed_out'); end if;
  select lower(email) into v_email from auth.users where id = v_uid;
  select * into m from members where user_id = v_uid;
  if found then
    select * into f from families where id = m.family_id;
    v_state := case when f.status = 'active' then 'ok' else 'disabled' end;
  else
    select * into i from invites where email = v_email and status = 'pending' order by created_at desc limit 1;
    v_state := case when i.id is null then 'no_family' when i.expires_at < now() then 'invite_expired' else 'invited' end;
  end if;
  return jsonb_build_object(
    'state', v_state,
    'user', jsonb_build_object('id', v_uid, 'email', v_email, 'first_name', m.first_name),
    'family', case when f.id is not null then jsonb_build_object('id', f.id, 'name', f.name, 'timezone', f.timezone) end,
    'super_admin', exists (select 1 from super_admins where user_id = v_uid),
    'invite', case when i.id is not null then jsonb_build_object(
                'kind', i.kind, 'expires_at', i.expires_at,
                'family_name', (select name from families where id = i.family_id)) end);
end $$;

-- The invitee, once signed in through the invite link, creates their family or joins one.
create function kids_rewards.accept_invite(p_first_name text, p_family_name text default null)
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare
  v_uid uuid := auth.uid();
  v_email text;
  i invites%rowtype;
  v_fam uuid;
  v_first text := btrim(coalesce(p_first_name, ''));
  v_name text;
begin
  if v_uid is null then return _fail('no_invite'); end if;
  if exists (select 1 from members where user_id = v_uid) then return _fail('already_member'); end if;
  select lower(email) into v_email from auth.users where id = v_uid;
  select * into i from invites where email = v_email and status = 'pending' order by created_at desc limit 1 for update;
  if not found then return _fail('no_invite'); end if;
  if i.expires_at < now() then return _fail('invite_expired'); end if;
  if char_length(v_first) not between 1 and 30 then return _fail('invalid_input'); end if;

  if i.kind = 'new_family' then
    v_name := coalesce(nullif(btrim(coalesce(p_family_name, '')), ''), left('Famille de ' || v_first, 30));
    if char_length(v_name) > 30 then return _fail('invalid_input'); end if;
    insert into families (name) values (v_name) returning id into v_fam;
    perform _seed_family(v_fam);
  else
    select id into v_fam from families where id = i.family_id and status = 'active';
    if not found then return _fail('invalid_invite'); end if;
  end if;

  insert into members (user_id, family_id, first_name) values (v_uid, v_fam, v_first);
  update invites set status = 'accepted', accepted_at = now(), family_id = v_fam where id = i.id;
  return _ok(my_status());
end $$;

-- Records an invite. The Edge Function "kids-rewards-accounts" calls this with the caller's
-- session, then sends the email with the service role.
--   new_family: super admin only.  join_family: any parent, into their own family.
create function kids_rewards.create_invite(p_pin text, p_email text, p_kind text)
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare
  st text := _check_pin(p_pin);
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_sa boolean := _is_super_admin();
  v_fam uuid;
  i invites%rowtype;
begin
  if st <> 'ok' then return _fail(st); end if;
  if v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' or char_length(v_email) > 254 then
    return _fail('invalid_email');
  end if;
  if p_kind = 'new_family' then
    if not v_sa then return _fail('not_allowed'); end if;
  elsif p_kind = 'join_family' then
    v_fam := _family();
  else
    return _fail('invalid_input');
  end if;
  if exists (select 1 from members m join auth.users u on u.id = m.user_id where lower(u.email) = v_email) then
    return _fail('already_member');
  end if;

  select * into i from invites where email = v_email and status = 'pending' for update;
  if found then
    if i.kind::text = p_kind and i.family_id is not distinct from v_fam then
      update invites set expires_at = now() + interval '7 days', invited_by = auth.uid(), created_at = now()
       where id = i.id returning * into i;
    elsif i.expires_at > now() and not v_sa then
      return _fail('already_invited');
    else
      update invites set status = 'revoked' where id = i.id;
      i := null;
    end if;
  end if;
  if i.id is null then
    insert into invites (email, kind, family_id, invited_by)
    values (v_email, p_kind::invite_kind, v_fam, auth.uid()) returning * into i;
  end if;
  return _ok(jsonb_build_object('id', i.id, 'email', i.email, 'kind', i.kind, 'expires_at', i.expires_at,
    'user_exists', exists (select 1 from auth.users where lower(email) = v_email)));
end $$;

-- Who may manage an invite: the super admin, or a parent of the family it joins.
create function kids_rewards._can_manage_invite(i kids_rewards.invites)
returns boolean language sql stable security definer
set search_path = kids_rewards, extensions, pg_temp as $$
  select _is_super_admin() or (i.kind = 'join_family' and i.family_id = _family())
$$;

-- "Renvoyer": a new 7-day window. The Edge Function then sends the email again.
create function kids_rewards.resend_invite(p_pin text, p_id uuid)
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare st text := _check_pin(p_pin); i invites%rowtype;
begin
  if st <> 'ok' then return _fail(st); end if;
  select * into i from invites where id = p_id and status = 'pending' for update;
  if not found or not _can_manage_invite(i) then return _fail('not_found'); end if;
  update invites set expires_at = now() + interval '7 days', created_at = now() where id = p_id returning * into i;
  return _ok(jsonb_build_object('id', i.id, 'email', i.email, 'kind', i.kind, 'expires_at', i.expires_at,
    'user_exists', exists (select 1 from auth.users where lower(email) = i.email)));
end $$;

create function kids_rewards.revoke_invite(p_pin text, p_id uuid)
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare st text := _check_pin(p_pin); i invites%rowtype;
begin
  if st <> 'ok' then return _fail(st); end if;
  select * into i from invites where id = p_id and status = 'pending' for update;
  if not found or not _can_manage_invite(i) then return _fail('not_found'); end if;
  update invites set status = 'revoked' where id = p_id;
  return _ok();
end $$;

-- ======================= parent mode: Famille tab =======================

create function kids_rewards.family_overview(p_pin text)
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare st text := _check_pin(p_pin); v_fam uuid := _family(); f families%rowtype;
begin
  if st <> 'ok' then return _fail(st); end if;
  select * into f from families where id = v_fam;
  return _ok(jsonb_build_object(
    'name', f.name,
    'timezone', f.timezone,
    'parents', coalesce((
      select jsonb_agg(jsonb_build_object('user_id', m.user_id, 'first_name', m.first_name, 'email', u.email,
                                          'is_me', m.user_id = auth.uid()) order by m.created_at)
        from members m join auth.users u on u.id = m.user_id where m.family_id = v_fam), '[]'::jsonb),
    'invites', coalesce((
      select jsonb_agg(jsonb_build_object('id', i.id, 'email', i.email, 'created_at', i.created_at,
                                          'expires_at', i.expires_at, 'expired', i.expires_at < now())
                       order by i.created_at desc)
        from invites i where i.family_id = v_fam and i.kind = 'join_family' and i.status = 'pending'), '[]'::jsonb)));
end $$;

create function kids_rewards.update_family(p_pin text, p_name text, p_timezone text)
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare st text := _check_pin(p_pin);
begin
  if st <> 'ok' then return _fail(st); end if;
  if char_length(btrim(coalesce(p_name, ''))) not between 1 and 30 then return _fail('invalid_input'); end if;
  if not exists (select 1 from pg_timezone_names where name = p_timezone) then return _fail('invalid_timezone'); end if;
  update families set name = btrim(p_name), timezone = p_timezone where id = _family();
  return _ok();
end $$;

create function kids_rewards.update_my_name(p_pin text, p_first_name text)
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare st text := _check_pin(p_pin);
begin
  if st <> 'ok' then return _fail(st); end if;
  if char_length(btrim(coalesce(p_first_name, ''))) not between 1 and 30 then return _fail('invalid_input'); end if;
  update members set first_name = btrim(p_first_name) where user_id = auth.uid();
  return _ok();
end $$;

-- ======================= super admin =======================
-- Needs the caller's family PIN too: the family tablet may be signed in with the super admin's account.

create function kids_rewards._check_admin(p_pin text)
returns text language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare st text := _check_pin(p_pin);
begin
  if st <> 'ok' then return st; end if;
  if not _is_super_admin() then return 'not_allowed'; end if;
  return 'ok';
end $$;

-- Families (names, parents, counts, activity: never their kids, tasks or history) and invites.
create function kids_rewards.admin_overview(p_pin text)
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare st text := _check_admin(p_pin); v_mine uuid := _family();
begin
  if st <> 'ok' then return _fail(st); end if;
  return _ok(jsonb_build_object(
    'families', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', f.id, 'name', f.name, 'status', f.status, 'created_at', f.created_at,
               'is_mine', f.id = v_mine,
               'kid_count', (select count(*) from kids k where k.family_id = f.id and k.active),
               'last_activity', greatest(f.created_at,
                  (select max(c.created_at) from completions c where c.family_id = f.id),
                  (select max(t.updated_at) from tasks t where t.family_id = f.id),
                  (select max(k.created_at) from kids k where k.family_id = f.id)),
               'parents', coalesce((
                  select jsonb_agg(jsonb_build_object('first_name', m.first_name, 'email', u.email) order by m.created_at)
                    from members m join auth.users u on u.id = m.user_id where m.family_id = f.id), '[]'::jsonb))
             order by f.created_at)
        from families f), '[]'::jsonb),
    'invites', coalesce((
      select jsonb_agg(x.j order by x.created_at desc) from (
        select i.created_at, jsonb_build_object(
                 'id', i.id, 'email', i.email, 'kind', i.kind,
                 'status', case when i.status = 'pending' and i.expires_at < now() then 'expired' else i.status::text end,
                 'family_name', f.name, 'invited_by', m.first_name,
                 'created_at', i.created_at, 'expires_at', i.expires_at, 'accepted_at', i.accepted_at) as j
          from invites i
          left join families f on f.id = i.family_id
          left join members m on m.user_id = i.invited_by
         order by i.created_at desc limit 100) x), '[]'::jsonb)));
end $$;

create function kids_rewards.admin_set_family_status(p_pin text, p_family uuid, p_status text)
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare st text := _check_admin(p_pin);
begin
  if st <> 'ok' then return _fail(st); end if;
  if p_family = _family() then return _fail('own_family'); end if;
  if p_status not in ('active', 'disabled') then return _fail('invalid_input'); end if;
  update families set status = p_status::family_status where id = p_family;
  if not found then return _fail('not_found'); end if;
  return _ok();
end $$;

-- Deletes the family and all its data. Returns its members' user ids: the Edge Function then
-- deletes those accounts with the service role.
create function kids_rewards.admin_delete_family(p_pin text, p_family uuid)
returns jsonb language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare st text := _check_admin(p_pin); v_users uuid[];
begin
  if st <> 'ok' then return _fail(st); end if;
  if p_family = _family() then return _fail('own_family'); end if;
  select coalesce(array_agg(user_id), '{}') into v_users from members where family_id = p_family;
  delete from invites where family_id = p_family;
  delete from families where id = p_family;
  if not found then return _fail('not_found'); end if;
  return _ok(jsonb_build_object('user_ids', to_jsonb(v_users)));
end $$;

-- One-time setup, from the SQL editor only (never granted to clients): links an existing
-- account to the family migrated from v2 ("Notre famille") and makes it the super admin.
create function kids_rewards.bootstrap_owner(p_email text, p_first_name text)
returns text language plpgsql security definer
set search_path = kids_rewards, extensions, pg_temp as $$
declare v_uid uuid; v_fam uuid;
begin
  select id into v_uid from auth.users where lower(email) = lower(btrim(p_email));
  if v_uid is null then raise exception 'No account for %: create it first in Authentication → Users', p_email; end if;
  select id into v_fam from families order by created_at limit 1;
  insert into members (user_id, family_id, first_name) values (v_uid, v_fam, btrim(p_first_name))
  on conflict (user_id) do update set family_id = excluded.family_id, first_name = excluded.first_name;
  insert into super_admins (user_id) values (v_uid) on conflict do nothing;
  return 'ok: ' || p_email || ' is a parent of "' || (select name from families where id = v_fam) || '" and the super admin';
end $$;

-- ======================= ownership: business functions run under RLS =======================

-- ALTER OWNER needs the new owner to have CREATE on the schema (postgres is not a superuser on
-- Supabase). Granted only for the handover, revoked right after.
grant create on schema kids_rewards to kids_rewards_api;
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as fn
      from pg_proc p
     where p.pronamespace = 'kids_rewards'::regnamespace
       and p.proname in ('_today', '_plan', '_assigned_kids', 'day_board', 'week_plan',
                         'complete_task', 'uncomplete_task', 'pending_count',
                         'admin_list_kids', 'upsert_kid', 'reorder_kids',
                         'admin_list_tasks', 'save_task', 'archive_task', 'upsert_task', 'delete_task',
                         'admin_list_rewards', 'upsert_reward', 'delete_reward',
                         'upsert_category', 'reorder_categories', 'delete_category',
                         'add_planned_items', 'remove_planned_item',
                         'list_pending', 'set_completions_status', 'set_completion', 'verify_pin')
  loop
    execute format('alter function %s owner to kids_rewards_api', r.fn);
  end loop;
end $$;
revoke create on schema kids_rewards from kids_rewards_api;

-- ======================= grants =======================

revoke execute on all functions in schema kids_rewards from public, anon, authenticated;

-- Helpers the RLS-bound functions (and RLS policies) call.
grant execute on function
  kids_rewards._family(), kids_rewards._check_pin(text), kids_rewards._fail(text, jsonb),
  kids_rewards._ok(jsonb), kids_rewards._slot_for(kids_rewards.slot, time)
to kids_rewards_api;
grant execute on function kids_rewards._family() to authenticated;
-- Read-only helpers (already callable before v3), now scoped to the caller's family by RLS.
grant execute on function
  kids_rewards._today(), kids_rewards._slot_for(kids_rewards.slot, time),
  kids_rewards._plan(date), kids_rewards._assigned_kids(uuid, date)
to authenticated;

-- The client API: signed-in accounts only. Every function scopes itself to the caller's family.
grant execute on function
  kids_rewards.my_status(), kids_rewards.accept_invite(text, text),
  kids_rewards.pin_status(), kids_rewards.setup_pin(text), kids_rewards.verify_pin(text),
  kids_rewards.change_pin(text, text), kids_rewards.reset_pin(),
  kids_rewards.day_board(date), kids_rewards.week_plan(uuid, date),
  kids_rewards.complete_task(uuid, uuid), kids_rewards.uncomplete_task(uuid, uuid), kids_rewards.pending_count(),
  kids_rewards.admin_list_kids(text), kids_rewards.upsert_kid(text, uuid, text, text, text, boolean),
  kids_rewards.reorder_kids(text, uuid[]),
  kids_rewards.admin_list_tasks(text),
  kids_rewards.save_task(text, uuid, text, text, int, uuid, boolean, text, int, text, boolean, uuid[], smallint[], text, text, boolean),
  kids_rewards.archive_task(text, uuid),
  kids_rewards.admin_list_rewards(text), kids_rewards.upsert_reward(text, uuid, text, text, int, uuid, boolean),
  kids_rewards.delete_reward(text, uuid),
  kids_rewards.upsert_category(text, uuid, text, text, text, text),
  kids_rewards.reorder_categories(text, text, uuid[]), kids_rewards.delete_category(text, uuid),
  kids_rewards.add_planned_items(text, uuid, uuid[], date, text, text), kids_rewards.remove_planned_item(text, uuid),
  kids_rewards.list_pending(text), kids_rewards.set_completions_status(text, uuid[], text),
  kids_rewards.set_completion(text, uuid, uuid, date, boolean),
  kids_rewards.create_invite(text, text, text), kids_rewards.resend_invite(text, uuid), kids_rewards.revoke_invite(text, uuid),
  kids_rewards.family_overview(text), kids_rewards.update_family(text, text, text), kids_rewards.update_my_name(text, text),
  kids_rewards.admin_overview(text), kids_rewards.admin_set_family_status(text, uuid, text),
  kids_rewards.admin_delete_family(text, uuid)
to authenticated;

grant execute on all functions in schema kids_rewards to service_role;
-- bootstrap_owner, _seed_family, _check_admin, _can_manage_invite: not reachable from the API.

notify pgrst, 'reload schema';
