import { useState, type FormEvent, type ReactNode } from 'react'
import { useNavigate } from 'react-router-dom'
import { useQueryClient } from '@tanstack/react-query'
import { acceptInvite, errorMessage } from '../../lib/api'
import { authErrorMessage, signOut } from '../../lib/auth'
import { qk } from '../../lib/queries'
import { supabase } from '../../lib/supabase'
import type { MyStatus } from '../../lib/types'

export const MIN_PASSWORD = 8

function SignOutLink({ label = 'Se déconnecter' }: { label?: string }) {
  return <button type="button" className="link-btn" onClick={() => signOut()}>{label}</button>
}

/** After clicking the invite link: first name, optional password, family name (new family). */
export function WelcomePage({ me }: { me: MyStatus }) {
  const qc = useQueryClient()
  const newFamily = me.invite?.kind === 'new_family'
  const [firstName, setFirstName] = useState('')
  const [familyName, setFamilyName] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const submit = async (e: FormEvent) => {
    e.preventDefault()
    setError(null)
    if (!firstName.trim()) return setError('Tape ton prénom')
    if (password && password.length < MIN_PASSWORD) return setError(`Le mot de passe doit avoir au moins ${MIN_PASSWORD} caractères`)
    setBusy(true)
    try {
      if (password) {
        const { error } = await supabase.auth.updateUser({ password })
        if (error) return setError(authErrorMessage(error))
      }
      const res = await acceptInvite(firstName.trim(), newFamily ? familyName.trim() || null : null)
      if (!res.ok) return setError(errorMessage(res))
      qc.setQueryData(qk.me(me.user.id), res.data)
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="gate">
      <form className="auth glass" onSubmit={submit} aria-label="Bienvenue">
        <p className="auth__logo" aria-hidden="true">👋</p>
        <h1 className="auth__title">Bienvenue !</h1>
        <p className="muted auth__sub">
          {newFamily
            ? 'Tu as été invité·e à créer le tableau de ta famille.'
            : <>Tu rejoins la famille <strong>{me.invite?.family_name}</strong>.</>}
        </p>

        <label className="field">
          <span className="field__label">Ton prénom</span>
          <input value={firstName} onChange={(e) => setFirstName(e.target.value)} maxLength={30} autoComplete="given-name"
            placeholder="Camille" required />
          <span className="field__hint">Les autres parents de la famille le verront.</span>
        </label>

        {newFamily && (
          <label className="field">
            <span className="field__label">Nom de ta famille</span>
            <input value={familyName} onChange={(e) => setFamilyName(e.target.value)} maxLength={30}
              placeholder={`Famille de ${firstName.trim() || '…'}`} />
          </label>
        )}

        <label className="field">
          <span className="field__label">Mot de passe <span className="field__hint">(optionnel)</span></span>
          <input type="password" autoComplete="new-password" value={password} onChange={(e) => setPassword(e.target.value)} />
          <span className="field__hint">Pratique sur la tablette. Sans mot de passe, tu te connectes avec un lien reçu par email.</span>
        </label>

        {error && <p className="form__error" role="alert">{error}</p>}
        <button type="submit" className="btn auth__wide" disabled={busy}>
          {newFamily ? '🎉 Créer ma famille' : '🎉 Rejoindre la famille'}
        </button>
        <p className="auth__hint">Connecté·e en tant que {me.user.email} · <SignOutLink label="Ce n'est pas moi" /></p>
      </form>
    </div>
  )
}

/** Signed in, but the app can't be used: no family, family disabled, or invite expired. */
export function StatusScreen({ me }: { me: MyStatus }) {
  const text = {
    disabled: ['🚫', 'Cette famille est désactivée.', "Contacte la personne qui t'a invité·e."],
    invite_expired: ['⌛', "Ton invitation n'est plus valable.", 'Demande une nouvelle invitation.'],
    no_family: ['🔐', "Ton compte n'est lié à aucune famille.", 'Demande une invitation.'],
  }[me.state as 'disabled' | 'invite_expired' | 'no_family'] ?? ['😕', 'Accès impossible.', '']
  return (
    <div className="gate">
      <div className="auth glass" role="alert">
        <p className="auth__logo" aria-hidden="true">{text[0]}</p>
        <h1 className="auth__title">{text[1]}</h1>
        <p className="muted auth__sub">{text[2]}</p>
        <p className="auth__hint">Connecté·e en tant que {me.user.email}</p>
        <button className="btn btn--ghost auth__wide" onClick={() => signOut()}>Se déconnecter</button>
      </div>
    </div>
  )
}

/** Opened from the "forgot password" email: the session is already signed in. */
export function NewPasswordPage() {
  const navigate = useNavigate()
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const submit = async (e: FormEvent) => {
    e.preventDefault()
    if (password.length < MIN_PASSWORD) return setError(`Au moins ${MIN_PASSWORD} caractères`)
    setBusy(true)
    const { error } = await supabase.auth.updateUser({ password })
    setBusy(false)
    if (error) return setError(authErrorMessage(error))
    navigate('/', { replace: true })
  }

  return (
    <div className="gate">
      <form className="auth glass" onSubmit={submit} aria-label="Nouveau mot de passe">
        <p className="auth__logo" aria-hidden="true">🔑</p>
        <h1 className="auth__title">Nouveau mot de passe</h1>
        <label className="field">
          <span className="field__label">Mot de passe</span>
          <input type="password" autoComplete="new-password" value={password} onChange={(e) => setPassword(e.target.value)} autoFocus />
        </label>
        {error && <p className="form__error" role="alert">{error}</p>}
        <button type="submit" className="btn auth__wide" disabled={busy}>Enregistrer</button>
        <SignOutLink />
      </form>
    </div>
  )
}

export function Splash({ children }: { children?: ReactNode }) {
  return <div className="gate"><div className="auth auth--splash">{children ?? <p className="muted">Chargement…</p>}</div></div>
}
