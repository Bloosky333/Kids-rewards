# Kids Rewards v3: Accounts, families & invitations

Status: **implemented** (10 Dec). See §11 for differences from this spec.. It extends [`SPEC.md`](SPEC.md) (v1) and [`SPEC-planning.md`](SPEC-planning.md) (v2).

## 1. Goals

1. Let friends use the app with **their own, fully separate data**.
2. Add **authentication** for adults (parents). Kids still have no login.
3. Group people into **families**. Every kid, task, reward, category, plan and completion belongs to exactly one family.
4. **Invite-only:** nobody can create an account unless the app owner (the super admin) invited them, or a parent invited them into their own family.

## 2. Decisions

| Topic | Decision |
|---|---|
| Parent login | **Magic link** and **email + password**, both on the login screen |
| Kid accounts | **None.** Kids stay profiles inside a family, like today |
| Shared tablet | A parent signs in once and the tablet **stays signed in** to the family. The board is free to use; **parent mode still needs the family PIN** |
| Parent phones | Stay signed in until sign-out (no idle expiry) |
| Account creation | **Invite only**, by an email invite link. Public sign-up is turned off |
| What a super-admin invite creates | A **new, empty family**, with the invitee as its first parent |
| Co-parents | **Any parent** can invite adults into **their own family**. Only the super admin can create new families |
| Families per adult | **One.** No family switcher |
| Roles in a family | **All parents are equal.** No owner, no viewer |
| Parent PIN | **One PIN per family**, set by the first parent who opens parent mode. A forgotten PIN is reset in the app, with no SQL (§5.4) |
| Super admin | You. Has an admin page: send/revoke invites, list families and members, disable or delete a family. **Cannot see a family's kids, tasks or history** |
| Existing data | Migrated into **your family**. The current PIN is kept. Nothing is lost |
| New family content | Default categories, a few **example tasks and rewards**, and an onboarding prompt to add kids |
| Invite validity | **7 days**, then it can be resent from the admin page |
| Emails | **Supabase built-in email** for now (see risk §9.1). Moving to custom SMTP later needs no code change |
| Family settings | A new parent-mode page: family name and **time zone** (today it is fixed to Europe/Brussels) |
| Out of scope for v3 | Leaving or removing an adult, self-serve family deletion, "sign out all devices", custom SMTP (§8) |

## 3. Concepts

- **Account:** a Supabase Auth user (email). Only adults have accounts.
- **Family:** the data container. It has a name, a time zone, a PIN and a status (`active` / `disabled`).
- **Member:** a link between an account and a family. An account has at most one membership.
- **Invite:** an email, a kind (`new_family` or `join_family`), the target family if it is a join, who sent it, an expiry date and a status (`pending` / `accepted` / `revoked` / `expired`).
- **Super admin:** a flag on your account, set once by SQL. Not a family role: you are also a normal parent in your own family.

## 4. Screens

### 4.1 Login (`/connexion`)

Shown to any device without a session.

```
┌──────────────────────────────┐
│        🎯 Missions           │
│  Email     [______________]  │
│  [ ✉️ Recevoir un lien ]      │
│  ─────────── ou ───────────  │
│  Mot de passe [__________]   │
│  [ Se connecter ]            │
│  Mot de passe oublié ?       │
│                              │
│  L'app est sur invitation.   │
└──────────────────────────────┘
```

- **Magic link:** "Lien envoyé ! Ouvre ton email sur cet appareil." Supabase never says whether the email exists, so uninvited people simply never get a working link (sign-up is off).
- **Password:** wrong email or password shows "Email ou mot de passe incorrect".
- **Forgot password:** sends a reset link (Supabase recovery email), which opens a "Nouveau mot de passe" screen.
- A signed-in account with **no family** (e.g. its family was deleted) sees "Ton compte n'est lié à aucune famille. Demande une invitation." and a sign-out button.
- A signed-in account whose family is **disabled** sees "Cette famille est désactivée." and a sign-out button.

### 4.2 Accepting an invite (`/invitation`)

1. The invitee clicks the email link, which signs them in (Supabase invite flow).
2. A welcome screen asks for **"Ton prénom"** (shown to other parents) and an optional **password** ("Tu pourras aussi te connecter par lien email").
3. Depending on the invite:
   - `new_family`: "Nom de ta famille" (default "Famille de <prénom>"), then the family is created with the starter kit (§6.3) and the board opens with an onboarding card: "Ajoute tes enfants pour commencer 👶" → parent mode, Enfants tab. Parent mode asks to choose the PIN first, like today.
   - `join_family`: "Tu rejoins la famille <nom>", then the board opens. The family PIN already exists, so the other parents share it.
- An expired or revoked invite shows "Cette invitation n'est plus valable. Demande-en une nouvelle."

### 4.3 Board and kid views

No visible change, except that they show only the signed-in family's data. The header gets nothing new: account actions live in parent mode, behind the PIN, so kids can't sign the tablet out.

### 4.4 Parent mode: new **👨‍👩‍👧 Famille** tab

Replaces and extends ⚙️ Réglages.

- **Famille:** name (1–30 chars) and time zone (a list of IANA zones, Europe first).
- **Parents:** the list of adults (first name, email, "toi"), and pending invites with "Renvoyer" / "Annuler".
- **Inviter un parent:** email field → sends a `join_family` invite. Error if the email already has an account in another family: "Cette personne a déjà une famille."
- **Code parent:** change the PIN (as today).
- **Mon compte:** my first name, set/change my password, **Se déconnecter** (with a confirmation: "Cet appareil devra se reconnecter").

### 4.5 Super-admin page (`/admin`)

Only for your account. Opened from a 🛡️ button in parent mode, visible to you only. It is also protected server-side (§7).

- **Inviter une nouvelle famille:** email → sends a `new_family` invite.
- **Invitations:** all invites (any kind) with status, sender, date; "Renvoyer" (sets a new 7-day expiry) and "Annuler".
- **Familles:** name, parents (first name + email), number of kids, created on, last activity (last completion or edit), status.
  - **Désactiver / Réactiver:** a disabled family's devices see the "désactivée" screen at their next request. Data is kept.
  - **Supprimer:** type the family name to confirm. Deletes the family and **all** its data, and deletes its members' accounts. Not possible for your own family.

## 5. Behaviour rules

### 5.1 Invite-only

- Supabase **"Allow new users to sign up" is turned off**. Accounts are created only by the server-side invite function (Supabase admin `inviteUserByEmail`).
- Super admin: may send `new_family` and `join_family` invites. Parents: `join_family` for their own family only.
- One pending invite per email: sending again replaces it (new expiry).
- An email that already has a membership can't be invited.
- Invites expire after **7 days**. Expiry is checked when the invite is accepted. Resending starts a new 7-day window.

### 5.2 Data isolation

- Every family-owned table gets a `family_id`: `kids`, `tasks`, `rewards`, `categories`, `planned_items`, `completions`. Family settings (PIN hash, failed attempts, lock time, time zone) move from the single-row `app_settings` into `families`.
- The "unique category name" rule becomes unique **per family**.
- Every read and write resolves the family **from the signed-in account** (`auth.uid()` → membership), never from a parameter sent by the client. A client can't ask for another family's data.
- `anon` (not signed in) loses all access: no table grants and no function execution.
- A **disabled** family is treated like having no family: every call fails with `family_disabled`.

### 5.3 Sessions

- Supabase session persisted in the browser (`persistSession: true`, `autoRefreshToken: true`). The tablet and phones stay signed in.
- The parent PIN stays in memory only and parent mode still re-locks after 5 minutes idle, as today.
- Offline: the cached lists stay visible, as today. If the refresh token has expired when back online, the login screen appears.

### 5.4 Family PIN

- Same rules as today (4 digits, 5 wrong tries → 1-minute lock), but per family.
- **"Code oublié ?"** now opens: "Reconnecte-toi pour choisir un nouveau code". The parent re-enters their password or gets a fresh magic link. A successful sign-in made **in the last 5 minutes** allows `reset_pin`, then the setup screen opens. This replaces the SQL reset in the README.

### 5.5 Super admin

- Identified by a `super_admins` table (one row: your user id), set by SQL. No UI to add another.
- Super-admin functions check that table. Normal family functions ignore it: as a parent, you see only your own family.

## 6. Data model & migration

### 6.1 New tables

```
families      (id, name, timezone, status active|disabled,
               pin_hash null, failed_attempts, locked_until, created_at)
members       (user_id pk → auth.users, family_id → families,
               first_name, created_at)            -- one row per account
invites       (id, email, kind new_family|join_family, family_id null,
               invited_by → auth.users, status, expires_at, created_at, accepted_at)
super_admins  (user_id pk → auth.users)
```

### 6.2 Changes to existing tables and functions

- Add `family_id uuid not null references families` to every family-owned table, with an index, and `on delete cascade` (only used by the super-admin delete).
- RLS: replace "public read" policies with `family_id = kids_rewards.current_family()` for `authenticated`. `current_family()` is a `security definer` helper that returns the caller's family, or raises `no_family` / `family_disabled`.
- Every existing function (`day_board`, `complete_task`, `upsert_*`, `admin_list_*`, PIN functions…) is updated to scope by `current_family()` and keeps its current signature where possible. The PIN functions read and write the family row instead of `app_settings`.
- `_today()` uses the family's time zone.
- `reset_pin()` (SQL) is replaced by the in-app flow of §5.4.

### 6.3 Starter kit for a new family

Created in the same transaction as the family:

- The default task and reward categories from the v1 seed.
- About 5 example tasks (e.g. 🛏️ Faire son lit, 🦷 Se brosser les dents, 🧸 Ranger sa chambre, 📚 Lire 10 minutes, 🍽️ Mettre la table), planned every day, assigned to "Tous les enfants".
- About 4 example rewards (e.g. 📺 30 min d'écran, 🍦 Une glace, 🎲 Choisir le jeu du soir, 🎬 Soirée film).

The exact list will be shown for validation before coding.

### 6.4 Migrating your data

One migration, in order:

1. Create the new tables.
2. Create **one family** ("Notre famille", Europe/Brussels) with the current PIN hash and lock state copied from `app_settings`.
3. Set `family_id` on every existing row to that family, then make the column `not null`.
4. After you have accepted your own invite (a one-time bootstrap, §6.5), link your account as a member and super admin.

Until step 4 is done, nobody can see the data, so the cut-over should be done in one sitting (≈10 minutes).

### 6.5 Bootstrap (one time)

1. Turn off public sign-up in Supabase (Authentication → Sign In / Providers → "Allow new users to sign up").
2. Create your user from the Supabase dashboard (Authentication → Users → Invite user).
3. Run one SQL statement (given in the README) that adds you to `super_admins` and links you to the migrated family.
4. Sign in on the tablet once.

## 7. Server-side pieces

- **Edge Function `invite`:** the only code that holds the service-role key. It checks the caller (super admin, or a parent of the target family), validates the email, writes the `invites` row and calls `auth.admin.inviteUserByEmail` with a redirect to `/invitation`. It also handles "Renvoyer".
- **Database function `accept_invite(first_name, family_name)`:** run by the newly signed-in invitee. It checks a pending, unexpired invite for `auth.email()`, creates the family and starter kit (for `new_family`) or the membership (for `join_family`), and marks the invite accepted.
- **Edge Function `admin_delete_family`:** deletes the family rows (cascade) and the members' auth users. Super admin only.
- Super-admin reads (`admin_families`, `admin_invites`) and `set_family_status` are `security definer` database functions that check `super_admins`.
- **Email templates** (Supabase dashboard): French text for invite, magic link and password reset.
- **Redirect URLs:** the Vercel production URL and `http://localhost:5173` are added to Supabase Auth's allowed redirect URLs.

## 8. Out of scope (possible later)

- Leaving a family, or removing another parent. In v3, only the super admin can remove someone, by deleting their family. A wrong co-parent invite can be cancelled while it is still pending.
- Self-serve family deletion (GDPR request handled by you via the admin page).
- "Sign out all devices" (workaround: change your password).
- Custom SMTP (Resend, Brevo…) and a custom sender name.
- Several families per adult, viewer role, per-parent PINs, kid logins.

## 9. Risks & notes

1. **Supabase built-in email is rate-limited** (a few emails per hour across the whole project) and may land in spam. Fine for a handful of friends; if invites or magic links stop arriving, switch to custom SMTP. That is a dashboard setting with no code change. Password sign-in is a fallback that sends no email.
2. **Shared Supabase project:** the *Personal* project also hosts another app. You confirmed it does not need open sign-up, so public sign-up is turned off for the whole project.
3. **The tablet is signed in as one parent.** Actions on it are recorded under that parent's account. Since all parents are equal and kids have no accounts, this has no visible effect.
4. **Magic links open in the browser that was used to read the email.** On the tablet's home-screen app, password sign-in is easier, so the login screen shows a hint: "Sur la tablette, utilise plutôt le mot de passe."

## 10. Delivery plan

1. **Schema & migration:** new tables, `family_id` everywhere, RLS, function updates, data migration. SQL tests extended with an isolation suite (family A can never read or write family B).
2. **Auth in the app:** login screen, persisted session, route guards, no-family and disabled screens.
3. **Invites:** Edge Function, `accept_invite`, welcome screen, starter kit.
4. **Parent mode Famille tab:** family settings, parents and invites, account, in-app PIN reset.
5. **Super-admin page.**
6. **Cut-over:** bootstrap (§6.5) on production, README update, e2e mock updated for login.

## 11. Implementation notes (differences from the spec above)

- **Isolation by function owner.** The existing board and parent functions were not rewritten. Their owner became `kids_rewards_api`, a role without `bypassrls`, so RLS policies (`family_id = _family()`) filter every row they touch. New rows get `family_id` from a column default. Composite foreign keys `(family_id, x_id)` make cross-family links impossible even through a forged id. Account, invite and admin functions stay owned by `postgres` and filter explicitly.
- **One Edge Function** (`kids-rewards-accounts`, actions `invite`, `resend`, `delete_family`) instead of two. All permission checks run in database functions with the caller's session. The function only sends emails and deletes accounts with the service role. Deploy it with `--no-verify-jwt`: it verifies the session itself.
- **The super-admin page is `/parent/admin`** (a 🛡️ Admin tab in parent mode), not `/admin`. Every admin call needs the family PIN too, because the family tablet may be signed in with the super admin's account.
- **Invites to an existing account** (e.g. someone whose first link expired) get a sign-in link instead of Supabase's invite email. The app shows the welcome screen either way. Supabase's link in the email expires after the project's Email OTP Expiration (1 h by default, 24 h max); the invite itself stays valid 7 days. While the account is unconfirmed (invite never opened) Supabase refuses magic links, so the Edge Function re-sends the invitation email instead: on *Renvoyer*, and from the login screen's *Recevoir un lien* (`login_link`, no session needed, only for an email with a pending, unexpired invite).
- **Forgotten PIN:** the check reads the session's `amr` claim (time of the last password or email-link sign-in, within 5 minutes). On the PIN pad, *Code oublié ?* offers the password, an email link to `/parent`, and "J'ai ouvert un lien de connexion il y a moins de 5 minutes" for when the link opened in another tab.
- **Starter kit:** the v1 seed: 8 categories; 3 daily missions (🛏️ Faire son lit, 🦷 Se brosser les dents, 📚 Lire 15 minutes); 2 bonus missions (🍽️ Mettre la table, 🤝 Aider sans qu'on demande); and 5 rewards (📱 30 min de tablette, 🎬 Choisir le film du soir, 🍦 Une glace, 🎠 Sortie au parc d'attractions, 🎁 Petit jouet surprise).
- **The board's empty state** ("Ajoute tes enfants…") is the onboarding card for a new family.
- **Signing out** sits in 👨‍👩‍👧 Famille → Mon compte, behind the PIN. Cached lists are cleared when another account (or nobody) signs in on the device.
- **`app_settings`** is kept but unused. The old `reset_pin()` (SQL editor) is replaced by `reset_pin()` for signed-in parents, with the recent-sign-in check. The bootstrap is `kids_rewards.bootstrap_owner(email, first_name)` (README).
- **The read-only helpers** `_plan`, `_assigned_kids`, `_today` and `_slot_for` stay callable by signed-in clients, as before v3. They now return only the caller's family data.
- **Modals render in a portal** on `<body>`: a dialog opened from a glass list row was clipped by the row's backdrop filter.
- **Tests:** `supabase/tests/v3_test.sql` (103 checks) and `supabase_stubs.sql` (local stand-ins for Supabase roles, `auth.users` and `auth.uid()/jwt()`). `v2_test.sql` now runs as a signed-in parent. The e2e mock fakes Supabase Auth and the Edge Function (28 scenarios).
