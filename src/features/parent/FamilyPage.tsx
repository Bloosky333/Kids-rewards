import { useEffect, useMemo, useState, type FormEvent } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { ConfirmDialog, Modal } from '../../components/Modal'
import { PinPad } from '../../components/PinPad'
import { useToast } from '../../components/Toast'
import { changePin, errorMessage, familyOverview, isAuthError, resendInvite, revokeInvite, sendInvite, updateFamily, updateMyName } from '../../lib/api'
import { authErrorMessage, signOut } from '../../lib/auth'
import { qk } from '../../lib/queries'
import { supabase } from '../../lib/supabase'
import type { InviteSent, RpcResult } from '../../lib/types'
import { useCurrentMe } from '../auth/AuthGate'
import { MIN_PASSWORD } from '../auth/AccountScreens'
import { useParentSession } from './ParentSession'
import { useAdminAction, useAdminQueryFn } from './useAdmin'

const shortDate = (iso: string) => new Date(iso).toLocaleDateString('fr-BE', { day: 'numeric', month: 'short' })

/** IANA time zones the browser knows, Europe first. */
function timeZones(current: string): string[] {
  const intl = Intl as unknown as { supportedValuesOf?: (k: string) => string[] }
  const all = intl.supportedValuesOf?.('timeZone') ?? ['Europe/Brussels', 'Europe/Paris', 'Europe/London', 'UTC']
  const list = all.includes(current) ? all : [current, ...all]
  return [...list.filter((z) => z.startsWith('Europe/')), ...list.filter((z) => !z.startsWith('Europe/'))]
}

/** Toast for an invite whose email may not have left (Supabase's built-in email is rate-limited). */
export function useInviteToast() {
  const toast = useToast()
  return (res: RpcResult<InviteSent>, what: string) => {
    if (!res.ok) return
    if (res.data.email_sent) toast(`${what} ✉️ ${res.data.email}`, 'success')
    else toast(`Invitation enregistrée, mais l'email n'est pas parti${res.data.email_error === 'rate_limited' ? " (limite d'emails atteinte)" : ''}. Touche « Renvoyer » plus tard.`, 'error')
  }
}

export function FamilyPage() {
  const me = useCurrentMe()
  const fam = useQuery({ queryKey: qk.adminFamily, queryFn: useAdminQueryFn(familyOverview) })
  const [changingPin, setChangingPin] = useState(false)

  return (
    <section>
      <div className="admin-head"><h1>👨‍👩‍👧 Famille</h1></div>
      {fam.isPending && <p className="muted">Chargement…</p>}
      {fam.isError && <p className="form__error">{(fam.error as Error).message}</p>}
      {fam.data && (
        <>
          <FamilySettings name={fam.data.name} timezone={fam.data.timezone} />
          <div className="panel glass">
            <h2>👪 Parents</h2>
            <ul className="rows">
              {fam.data.parents.map((p) => (
                <li key={p.user_id} className="row">
                  <span className="row__emoji" aria-hidden="true">🧑</span>
                  <span className="row__main">
                    <span className="row__name">{p.first_name}{p.is_me && <span className="tag"> toi</span>}</span>
                    <span className="row__desc">{p.email}</span>
                  </span>
                </li>
              ))}
              {fam.data.invites.map((i) => <PendingInvite key={i.id} invite={i} />)}
            </ul>
            <InviteParent />
          </div>
        </>
      )}

      <div className="panel glass">
        <h2>🔑 Code parent</h2>
        <p className="muted">Le même code pour tous les parents de la famille. Il protège le mode parent sur la tablette.</p>
        <button className="btn" onClick={() => setChangingPin(true)}>Changer le code parent</button>
      </div>

      <MyAccount firstName={me.user.first_name ?? ''} email={me.user.email} />
      {changingPin && <ChangePin onDone={() => setChangingPin(false)} />}
    </section>
  )
}

function FamilySettings({ name, timezone }: { name: string; timezone: string }) {
  const run = useAdminAction()
  const [draft, setDraft] = useState({ name, timezone })
  useEffect(() => setDraft({ name, timezone }), [name, timezone])
  const zones = useMemo(() => timeZones(timezone), [timezone])
  const dirty = draft.name.trim() !== name || draft.timezone !== timezone

  const save = (e: FormEvent) => {
    e.preventDefault()
    run((pin) => updateFamily(pin, draft.name.trim(), draft.timezone), 'Famille modifiée ✅')
  }
  return (
    <form className="panel glass form" onSubmit={save} aria-label="Réglages de la famille">
      <h2>🏡 Ma famille</h2>
      <div className="form__row">
        <label className="field field--grow">
          <span className="field__label">Nom de la famille</span>
          <input value={draft.name} maxLength={30} onChange={(e) => setDraft({ ...draft, name: e.target.value })} required />
        </label>
        <label className="field field--grow">
          <span className="field__label">Fuseau horaire</span>
          <select value={draft.timezone} onChange={(e) => setDraft({ ...draft, timezone: e.target.value })}>
            {zones.map((z) => <option key={z} value={z}>{z.replace(/_/g, ' ')}</option>)}
          </select>
        </label>
      </div>
      <p className="form__hint">Le fuseau horaire décide quand une nouvelle journée commence sur le tableau.</p>
      <div><button type="submit" className="btn" disabled={!dirty || !draft.name.trim()}>Enregistrer</button></div>
    </form>
  )
}

function PendingInvite({ invite }: { invite: { id: string; email: string; expires_at: string; expired: boolean } }) {
  const run = useAdminAction()
  const inviteToast = useInviteToast()
  const [confirm, setConfirm] = useState(false)
  return (
    <li className="row row--inactive">
      <span className="row__emoji" aria-hidden="true">✉️</span>
      <span className="row__main">
        <span className="row__name">{invite.email}</span>
        <span className="row__desc">{invite.expired ? 'Invitation expirée' : `Invitée · valable jusqu'au ${shortDate(invite.expires_at)}`}</span>
      </span>
      <span className="row__actions">
        <button className="btn btn--small btn--ghost" onClick={async () => inviteToast(await run((pin) => resendInvite(pin, invite.id)), 'Invitation renvoyée')}>
          Renvoyer
        </button>
        <button className="icon-btn" onClick={() => setConfirm(true)} aria-label={`Annuler l'invitation de ${invite.email}`}>🗑️</button>
      </span>
      {confirm && (
        <ConfirmDialog title="Annuler l'invitation ?" message={`Le lien envoyé à ${invite.email} ne marchera plus.`}
          confirmLabel="Annuler l'invitation" onCancel={() => setConfirm(false)}
          onConfirm={async () => { await run((pin) => revokeInvite(pin, invite.id), 'Invitation annulée'); setConfirm(false) }} />
      )}
    </li>
  )
}

function InviteParent() {
  const run = useAdminAction()
  const inviteToast = useInviteToast()
  const [email, setEmail] = useState('')
  const [busy, setBusy] = useState(false)
  const submit = async (e: FormEvent) => {
    e.preventDefault()
    setBusy(true)
    const res = await run((pin) => sendInvite(pin, email.trim(), 'join_family'))
    setBusy(false)
    inviteToast(res, 'Invitation envoyée')
    if (res.ok) setEmail('')
  }
  return (
    <form className="form invite-form" onSubmit={submit} aria-label="Inviter un parent">
      <label className="field field--grow">
        <span className="field__label">Inviter un parent (conjoint, grand-parent…)</span>
        <input type="email" inputMode="email" placeholder="email@exemple.be" value={email} onChange={(e) => setEmail(e.target.value)} required />
      </label>
      <button type="submit" className="btn" disabled={busy || !email.trim()}>✉️ Inviter</button>
      <p className="form__hint">Il ou elle reçoit un lien valable 7 jours et aura les mêmes droits que toi.</p>
    </form>
  )
}

function MyAccount({ firstName, email }: { firstName: string; email: string }) {
  const run = useAdminAction()
  const toast = useToast()
  const qc = useQueryClient()
  const [name, setName] = useState(firstName)
  const [password, setPassword] = useState('')
  const [confirmOut, setConfirmOut] = useState(false)
  useEffect(() => setName(firstName), [firstName])

  const saveName = async (e: FormEvent) => {
    e.preventDefault()
    const res = await run((pin) => updateMyName(pin, name.trim()), 'Prénom modifié ✅')
    if (res.ok) await qc.invalidateQueries({ queryKey: ['public', 'me'] })
  }
  const savePassword = async (e: FormEvent) => {
    e.preventDefault()
    if (password.length < MIN_PASSWORD) return toast(`Au moins ${MIN_PASSWORD} caractères`, 'error')
    const { error } = await supabase.auth.updateUser({ password })
    if (error) return toast(authErrorMessage(error), 'error')
    setPassword('')
    toast('Mot de passe enregistré 🔑', 'success')
  }

  return (
    <div className="panel glass">
      <h2>🙂 Mon compte</h2>
      <p className="muted">Connecté·e en tant que <strong>{email}</strong></p>
      <form className="form invite-form" onSubmit={saveName} aria-label="Mon prénom">
        <label className="field field--grow">
          <span className="field__label">Mon prénom</span>
          <input value={name} maxLength={30} onChange={(e) => setName(e.target.value)} required />
        </label>
        <button type="submit" className="btn btn--ghost" disabled={!name.trim() || name.trim() === firstName}>Enregistrer</button>
      </form>
      <form className="form invite-form" onSubmit={savePassword} aria-label="Mot de passe">
        <label className="field field--grow">
          <span className="field__label">Nouveau mot de passe</span>
          <input type="password" autoComplete="new-password" value={password} onChange={(e) => setPassword(e.target.value)} />
        </label>
        <button type="submit" className="btn btn--ghost" disabled={!password}>Enregistrer</button>
      </form>
      <button className="btn btn--danger" onClick={() => setConfirmOut(true)}>🚪 Se déconnecter</button>
      {confirmOut && (
        <ConfirmDialog title="Se déconnecter ?" confirmLabel="Se déconnecter"
          message="Cet appareil devra se reconnecter (email et mot de passe, ou lien) pour afficher le tableau."
          onCancel={() => setConfirmOut(false)} onConfirm={() => signOut()} />
      )}
    </div>
  )
}

function ChangePin({ onDone }: { onDone: () => void }) {
  const { pin, setPin, lock } = useParentSession()
  const toast = useToast()
  const [first, setFirst] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)

  const submit = async (code: string) => {
    if (!first) {
      setFirst(code)
      setError(null)
      return
    }
    if (code !== first) {
      setFirst(null)
      setError('Les codes ne correspondent pas, recommence')
      return false
    }
    // Called directly, not through useAdminAction: its list refresh would run with the old PIN
    // (a "wrong code" for the server) before setPin stores the new one.
    const res = await changePin(pin ?? '', code)
    if (res.ok) {
      setPin(code)
      toast('Code modifié ✅', 'success')
      onDone()
      return
    }
    toast(errorMessage(res), 'error')
    if (isAuthError(res.error)) lock()
    setFirst(null)
    return false
  }

  return (
    <Modal title="Changer le code parent" onClose={onDone}>
      <PinPad
        key={first ? 'confirm' : 'first'}
        title={first ? 'Confirme le nouveau code' : 'Nouveau code'}
        subtitle={first ? 'Tape le même code une 2e fois' : '4 chiffres'}
        onComplete={submit}
        error={error}
      />
    </Modal>
  )
}
