# Missions & Boutique 🎯🎁

A tablet-first family **day board**, inspired by Skylight. It has one column per kid, with tasks planned by time of day (Matin, Midi, Après-midi, Soir). Kids tick their tasks with a celebration, open their own space (Ma journée · Missions bonus · Boutique), and see the points they earned today. Parents manage kids, schedules and rewards in a PIN-protected parent mode. Balances stay with physical fake bills.

Since v3 the app is **invite-only and multi-family**: parents sign in (email link or password), every family's data is separate, and only the owner (super admin) can let a new family in.

Specs: [`SPEC.md`](SPEC.md) (v1: catalog, PIN, design), [`SPEC-planning.md`](SPEC-planning.md) (v2: kids, planning, completions) and [`SPEC-accounts.md`](SPEC-accounts.md) (v3: accounts, families, invitations).

- **Stack:** React 18 + Vite + TypeScript, TanStack Query, `vite-plugin-pwa`, emoji-mart (French search via emojibase).
- **Backend:** Supabase project *Personal*, dedicated `kids_rewards` schema, Supabase Auth, and one Edge Function ([`supabase/functions/kids-rewards-accounts`](supabase/functions/kids-rewards-accounts/index.ts)) for invite emails and account deletion. Migrations are in [`supabase/migrations`](supabase/migrations).

## Run locally

```bash
npm install
npm run dev        # http://localhost:5173
npm run build      # type-check + production build in dist/
```

`.env` holds the Supabase URL and **publishable** key. Both are public by design: security comes from Supabase Auth, RLS scoped to the signed-in account's family, and the PIN-checked database functions.

## One-time Supabase setup

1. **Project Settings → Data API → Exposed schemas**: `kids_rewards` must be listed (already done on *Personal*).
2. Apply the migrations in `supabase/migrations`.

### Cut-over to v3 (accounts) — do it in one sitting

Once the v3 migrations are applied, the old app (no sign-in) stops working, and nobody sees the data until step 6. Your kids, tasks, history and PIN move into one family, **"Notre famille"** (rename it later in 👨‍👩‍👧 Famille).

1. **Authentication → Sign In / Providers → Email**: turn **off** "Allow new users to sign up". Keep the Email provider on. Accounts are then created only by invitations.
2. **Authentication → URL Configuration**: Site URL = `https://kids-rewards-rho.vercel.app`; add these redirect URLs: `https://kids-rewards-rho.vercel.app/**` and `http://localhost:5173/**`.
3. **Authentication → Emails → Templates** (optional): French text for *Invite user*, *Magic Link* and *Reset Password*.
4. Deploy the Edge Function, with JWT verification off (it checks the session itself):
   `supabase functions deploy kids-rewards-accounts --no-verify-jwt`
5. **Authentication → Users → Add user → Create new user**: your email and a password, "Auto Confirm User" ticked.
6. **SQL Editor**: `select kids_rewards.bootstrap_owner('your@email', 'YourFirstName');` links your account to "Notre famille" and makes you the super admin.
7. Deploy the new frontend, then sign in on the tablet with your password. The board opens with your data.

### Inviting people

| Who | Where | Gets |
|---|---|---|
| A friend (new family) | Parent mode → 🛡️ Admin → *Inviter une nouvelle famille* (super admin only) | Their own empty family, with starter categories, missions and rewards |
| A co-parent (partner, grandparent) | Parent mode → 👨‍👩‍👧 Famille → *Inviter un parent* (any parent) | Access to the same family, with the same rights |

Invites are valid **7 days** and can be resent or cancelled. The link inside the email expires much sooner: after Supabase's **Email OTP Expiration** (Authentication → Sign In / Providers → Email; this project uses 1 h, the maximum is 24 h, so set it to `86400`). After that, the invitee enters their email on the login screen and taps *Recevoir un lien*: while the invite is pending, the app sends the invitation email again (or, from the Famille/Admin page, tap *Renvoyer*).

⚠️ **Emails** use Supabase's built-in sender, which allows only a few emails per hour for the whole project and may land in spam. If invites or links stop arriving, set up custom SMTP (Resend, Brevo…) in **Authentication → Emails → SMTP Settings**. No code change is needed. Password sign-in sends no email.

## Parent PIN

| Need | How |
|---|---|
| Set the first PIN | Tap 🔒 → *Choisis ton code parent* (only possible while your family has no PIN) |
| Change it | Parent mode → 👨‍👩‍👧 Famille → *Changer le code parent* |
| Forgot it | 🔒 → *Code oublié ?* → re-enter your password (or open a fresh email link), then choose a new PIN |

There is one PIN per family, shared by its parents. After 5 wrong codes, the server refuses PIN checks for that family for 1 minute. Parent mode locks again after 5 minutes of inactivity. Signing out of a device (👨‍👩‍👧 Famille → *Se déconnecter*) is behind the PIN, so kids can't sign the tablet out.

## Deploy (Vercel)

Live at **https://kids-rewards-rho.vercel.app**: Vercel project `kids-rewards`, linked to this GitHub repo. Every push to the production branch (currently `claude/kids-rewards-manager-7n9vzo`) redeploys automatically.

`vercel.json` sets up the Vite build and SPA routing. No environment variables are required (`.env` is committed). To use other values, set `VITE_SUPABASE_URL` / `VITE_SUPABASE_ANON_KEY` in the Vercel project.

## Tests

- **Database:** run on a fresh local Postgres 16+ with the Supabase stand-ins from [`supabase/tests/supabase_stubs.sql`](supabase/tests/supabase_stubs.sql) (its header has the exact commands), then all `supabase/migrations/*.sql`:
  - `v2_test.sql`: 42 checks on planning, team bonus, the once-a-day bonus rule, weekday rules, one-off items, archiving and permissions, run as a signed-in parent.
  - `v3_test.sql`: 103 checks on accounts and families: anon has no access, isolation (a family can never read or change another family's kids, tasks, plans or completions), invites (who can send what, expiry, resend, conflicts), the starter kit, per-family PIN and lockout, the forgotten-PIN flow, time zones, and the super admin (disable, delete, no access to kids' data).
- **UI:** `e2e/mock-e2e.cjs` drives the production build in Chromium against an in-memory mock of the API, Supabase Auth and the Edge Function. It covers 28 scenarios: login (invite-only, wrong password, session kept), kids, the task form, board ticking, team bonus, other days, parent fixes, week plan, archiving, regressions, the phone layout, offline, the Famille tab, the admin page, accepting invites (new family and co-parent), the forgotten PIN, a disabled family and deleting a family. See the header of the file for usage.

## Install on the tablet

Open the deployed URL in the tablet browser → *Add to Home screen*. It then opens full-screen, and the last loaded lists stay visible offline.
