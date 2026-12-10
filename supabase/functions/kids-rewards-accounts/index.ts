// Kids Rewards v3: the only code holding the service-role key (see SPEC-accounts.md §7).
//
// POST { action, pin, ... } with the signed-in user's session (supabase.functions.invoke):
//   invite         { email, kind: 'new_family' | 'join_family', redirect_to }
//   resend         { invite_id, redirect_to }
//   delete_family  { family_id }
//
// One action needs no session (the login page calls it with the public key):
//   login_link     { email, redirect_to }  -> { ok, data: { sent } }
// Supabase won't send a magic link to an invited account that has not opened its invite yet
// (and sign-ups are off), so for an address with a pending, unexpired invite this sends the
// invitation email again. Any other address: sent = false, nothing happens.
//
// Every permission check (PIN, super admin, own family…) happens in the database functions,
// which run with the CALLER's session. This function only does what needs the service role:
// sending the invite email and deleting accounts.
//
// Deploy with JWT verification off (the function checks the session itself, which also works
// with the new publishable/secret API keys):
//   supabase functions deploy kids-rewards-accounts --no-verify-jwt
import { createClient } from 'npm:@supabase/supabase-js@2'

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } })
const fail = (error: string, extra: Record<string, unknown> = {}, status = 200) => reply({ ok: false, error, ...extra }, status)

type RpcResult = { ok: true; data: any } | { ok: false; error: string; [k: string]: unknown }

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  if (req.method !== 'POST') return fail('invalid_input', {}, 405)

  const url = Deno.env.get('SUPABASE_URL')!
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  const publicKey = req.headers.get('apikey') ?? Deno.env.get('SUPABASE_ANON_KEY')!
  const authorization = req.headers.get('Authorization') ?? ''
  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } })

  let body: Record<string, any>
  try {
    body = await req.json()
  } catch {
    return fail('invalid_input')
  }

  // Invite email while the account is unconfirmed (Supabase re-sends the invitation to an invited,
  // unconfirmed user), else a sign-in link (the account is confirmed: inviteUserByEmail says email_exists).
  const sendEmail = async (email: string, redirectTo: string | undefined) => {
    const options = redirectTo && /^https?:\/\//.test(redirectTo) ? redirectTo : undefined
    let { error } = await admin.auth.admin.inviteUserByEmail(email, { redirectTo: options })
    if (error && (error.code === 'email_exists' || error.status === 422)) {
      ;({ error } = await createClient(url, publicKey, { auth: { persistSession: false } }).auth.signInWithOtp({
        email,
        options: { shouldCreateUser: false, emailRedirectTo: options },
      }))
    }
    if (error) console.error('[email]', email, error)
    return error ? { email_sent: false, email_error: error.status === 429 ? 'rate_limited' : error.message } : { email_sent: true }
  }

  if (body.action === 'login_link') {
    const email = String(body.email ?? '').trim().toLowerCase()
    if (!email || email.length > 320) return fail('invalid_input')
    const { data, error } = await admin
      .schema('kids_rewards')
      .from('invites')
      .select('id')
      .eq('email', email)
      .eq('status', 'pending')
      .gt('expires_at', new Date().toISOString())
      .limit(1)
    if (error) {
      console.error('[login_link]', error)
      return fail('network')
    }
    if (!data?.length) return reply({ ok: true, data: { sent: false } })
    const sent = await sendEmail(email, body.redirect_to)
    if (!sent.email_sent) return fail(sent.email_error === 'rate_limited' ? 'rate_limited' : 'network')
    return reply({ ok: true, data: { sent: true } })
  }

  if (!authorization.startsWith('Bearer ')) return fail('not_allowed', {}, 401)

  // Client acting as the caller: RLS and the database permission checks apply.
  const asCaller = createClient(url, publicKey, {
    global: { headers: { Authorization: authorization } },
    db: { schema: 'kids_rewards' },
    auth: { persistSession: false, autoRefreshToken: false },
  })
  const { data: who, error: whoError } = await asCaller.auth.getUser(authorization.slice(7))
  if (whoError || !who?.user) return fail('not_allowed', {}, 401)

  const rpc = async (fn: string, args: Record<string, unknown>): Promise<RpcResult> => {
    const { data, error } = await asCaller.rpc(fn, args)
    if (error) {
      console.error(`[rpc ${fn}]`, error)
      return { ok: false, error: 'network' }
    }
    return data as RpcResult
  }

  switch (body.action) {
    case 'invite':
    case 'resend': {
      const r =
        body.action === 'invite'
          ? await rpc('create_invite', { p_pin: body.pin, p_email: body.email, p_kind: body.kind })
          : await rpc('resend_invite', { p_pin: body.pin, p_id: body.invite_id })
      if (!r.ok) return reply(r)
      const sent = await sendEmail(r.data.email, body.redirect_to)
      return reply({ ok: true, data: { ...r.data, ...sent } })
    }

    case 'delete_family': {
      const r = await rpc('admin_delete_family', { p_pin: body.pin, p_family: body.family_id })
      if (!r.ok) return reply(r)
      const ids: string[] = r.data.user_ids ?? []
      let deleted = 0
      for (const id of ids) {
        const { error } = await admin.auth.admin.deleteUser(id)
        if (error) console.error('[deleteUser]', id, error)
        else deleted++
      }
      return reply({ ok: true, data: { accounts: ids.length, deleted_accounts: deleted } })
    }

    default:
      return fail('invalid_input')
  }
})
