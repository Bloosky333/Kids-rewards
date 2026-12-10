import { useState, type FormEvent } from 'react'
import { Navigate } from 'react-router-dom'
import { useQuery } from '@tanstack/react-query'
import { ConfirmDialog, Modal } from '../../components/Modal'
import { adminOverview, adminSetFamilyStatus, deleteFamily, resendInvite, revokeInvite, sendInvite } from '../../lib/api'
import { qk } from '../../lib/queries'
import type { AdminFamily, AdminInvite } from '../../lib/types'
import { useCurrentMe } from '../auth/AuthGate'
import { useInviteToast } from './FamilyPage'
import { useAdminAction, useAdminQueryFn } from './useAdmin'

const day = (iso: string) => new Date(iso).toLocaleDateString('fr-BE', { day: 'numeric', month: 'short', year: 'numeric' })
const STATUS: Record<AdminInvite['status'], string> = {
  pending: '⏳ En attente', accepted: '✅ Acceptée', revoked: '🚫 Annulée', expired: '⌛ Expirée',
}

/** Super admin only (SPEC-accounts.md §4.5): invites, families, disable/delete. Never a family's kids or tasks. */
export function AdminPage() {
  const me = useCurrentMe()
  const data = useQuery({ queryKey: qk.adminOverview, queryFn: useAdminQueryFn(adminOverview), enabled: me.super_admin })
  if (!me.super_admin) return <Navigate to="/parent/missions" replace />

  return (
    <section>
      <div className="admin-head"><h1>🛡️ Administration</h1></div>
      <InviteFamily />
      {data.isPending && <p className="muted">Chargement…</p>}
      {data.isError && <p className="form__error">{(data.error as Error).message}</p>}
      {data.data && (
        <>
          <div className="panel glass">
            <h2>🏠 Familles ({data.data.families.length})</h2>
            <ul className="rows">{data.data.families.map((f) => <FamilyRow key={f.id} f={f} />)}</ul>
          </div>
          <div className="panel glass">
            <h2>✉️ Invitations</h2>
            {data.data.invites.length === 0 && <p className="muted">Aucune invitation pour l'instant.</p>}
            <ul className="rows">{data.data.invites.map((i) => <InviteRow key={i.id} i={i} />)}</ul>
          </div>
        </>
      )}
    </section>
  )
}

function InviteFamily() {
  const run = useAdminAction()
  const inviteToast = useInviteToast()
  const [email, setEmail] = useState('')
  const [busy, setBusy] = useState(false)
  const submit = async (e: FormEvent) => {
    e.preventDefault()
    setBusy(true)
    const res = await run((pin) => sendInvite(pin, email.trim(), 'new_family'))
    setBusy(false)
    inviteToast(res, 'Invitation envoyée')
    if (res.ok) setEmail('')
  }
  return (
    <form className="panel glass form invite-form" onSubmit={submit} aria-label="Inviter une nouvelle famille">
      <label className="field field--grow">
        <span className="field__label">Inviter une nouvelle famille</span>
        <input type="email" inputMode="email" placeholder="ami@exemple.be" value={email} onChange={(e) => setEmail(e.target.value)} required />
      </label>
      <button type="submit" className="btn" disabled={busy || !email.trim()}>✉️ Inviter</button>
      <p className="form__hint">Cette personne crée sa propre famille, avec des données séparées des tiennes. Lien valable 7 jours.</p>
    </form>
  )
}

function FamilyRow({ f }: { f: AdminFamily }) {
  const run = useAdminAction()
  const [confirm, setConfirm] = useState<'disable' | 'delete' | null>(null)
  const [typed, setTyped] = useState('')
  const disabled = f.status === 'disabled'

  return (
    <li className={`row ${disabled ? 'row--inactive' : ''}`}>
      <span className="row__emoji" aria-hidden="true">{disabled ? '🚫' : '🏡'}</span>
      <span className="row__main">
        <span className="row__name">{f.name}{f.is_mine && <span className="tag"> ta famille</span>}{disabled && <span className="tag"> désactivée</span>}</span>
        <span className="row__desc">
          {f.parents.length ? f.parents.map((p) => `${p.first_name} (${p.email})`).join(', ') : 'Aucun parent'}
        </span>
        <span className="row__meta">
          👧 {f.kid_count} enfant{f.kid_count > 1 ? 's' : ''} · créée le {day(f.created_at)} · dernière activité le {day(f.last_activity)}
        </span>
      </span>
      {!f.is_mine && (
        <span className="row__actions">
          {disabled ? (
            <button className="btn btn--small btn--ghost" onClick={() => run((pin) => adminSetFamilyStatus(pin, f.id, 'active'), 'Famille réactivée ✅')}>Réactiver</button>
          ) : (
            <button className="btn btn--small btn--ghost" onClick={() => setConfirm('disable')}>Désactiver</button>
          )}
          <button className="icon-btn" onClick={() => { setTyped(''); setConfirm('delete') }} aria-label={`Supprimer ${f.name}`}>🗑️</button>
        </span>
      )}
      {confirm === 'disable' && (
        <ConfirmDialog title={`Désactiver « ${f.name} » ?`} confirmLabel="Désactiver"
          message="Ses appareils afficheront « Cette famille est désactivée ». Les données sont gardées, tu peux réactiver à tout moment."
          onCancel={() => setConfirm(null)}
          onConfirm={async () => { await run((pin) => adminSetFamilyStatus(pin, f.id, 'disabled'), 'Famille désactivée'); setConfirm(null) }} />
      )}
      {confirm === 'delete' && (
        <Modal title={`Supprimer « ${f.name} » ?`} onClose={() => setConfirm(null)} footer={
          <>
            <button className="btn btn--ghost" onClick={() => setConfirm(null)}>Annuler</button>
            <button className="btn btn--danger" disabled={typed.trim() !== f.name}
              onClick={async () => { const r = await run((pin) => deleteFamily(pin, f.id), 'Famille supprimée'); if (r.ok) setConfirm(null) }}>
              Supprimer définitivement
            </button>
          </>
        }>
          <p className="confirm-text">Tout est effacé : enfants, missions, récompenses, historique, et les comptes de ses parents. C'est irréversible.</p>
          <label className="field">
            <span className="field__label">Tape <strong>{f.name}</strong> pour confirmer</span>
            <input value={typed} onChange={(e) => setTyped(e.target.value)} autoFocus />
          </label>
        </Modal>
      )}
    </li>
  )
}

function InviteRow({ i }: { i: AdminInvite }) {
  const run = useAdminAction()
  const inviteToast = useInviteToast()
  const open = i.status === 'pending' || i.status === 'expired'
  return (
    <li className={`row ${open ? '' : 'row--inactive'}`}>
      <span className="row__emoji" aria-hidden="true">{i.kind === 'new_family' ? '🏡' : '👪'}</span>
      <span className="row__main">
        <span className="row__name">{i.email}</span>
        <span className="row__desc">
          {i.kind === 'new_family' ? 'Nouvelle famille' : `Rejoindre ${i.family_name ?? '?'}`}
          {i.kind === 'new_family' && i.family_name ? ` → ${i.family_name}` : ''}
          {i.invited_by ? ` · par ${i.invited_by}` : ''}
        </span>
        <span className="row__meta">{STATUS[i.status]} · envoyée le {day(i.created_at)}</span>
      </span>
      {open && (
        <span className="row__actions">
          <button className="btn btn--small btn--ghost" onClick={async () => inviteToast(await run((pin) => resendInvite(pin, i.id)), 'Invitation renvoyée')}>Renvoyer</button>
          {i.status === 'pending' && (
            <button className="icon-btn" onClick={() => run((pin) => revokeInvite(pin, i.id), 'Invitation annulée')} aria-label={`Annuler l'invitation de ${i.email}`}>🚫</button>
          )}
        </span>
      )}
    </li>
  )
}
