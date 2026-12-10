import { useState, type FormEvent } from 'react'
import { useQueryClient } from '@tanstack/react-query'
import { Modal } from '../../components/Modal'
import { errorMessage, resetPin } from '../../lib/api'
import { authErrorMessage } from '../../lib/auth'
import { qk } from '../../lib/queries'
import { appUrl, supabase } from '../../lib/supabase'
import { useCurrentMe } from '../auth/AuthGate'

/**
 * Forgotten family PIN (SPEC-accounts.md §5.4): the parent proves who they are again
 * (password, or a fresh email link), then the server clears the PIN and the app asks for a new one.
 */
export function ForgotPin({ onClose }: { onClose: () => void }) {
  const me = useCurrentMe()
  const qc = useQueryClient()
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [linkSent, setLinkSent] = useState(false)

  const reset = async () => {
    const res = await resetPin()
    if (!res.ok) return setError(errorMessage(res))
    await qc.invalidateQueries({ queryKey: qk.pinStatus })
    onClose()
  }

  const withPassword = async (e: FormEvent) => {
    e.preventDefault()
    if (!password) return setError('Tape ton mot de passe')
    setBusy(true)
    setError(null)
    const { error } = await supabase.auth.signInWithPassword({ email: me.user.email, password })
    if (error) setError(authErrorMessage(error))
    else await reset()
    setBusy(false)
  }

  const sendLink = async () => {
    setBusy(true)
    setError(null)
    const { error } = await supabase.auth.signInWithOtp({
      email: me.user.email,
      options: { shouldCreateUser: false, emailRedirectTo: appUrl('/parent') },
    })
    setBusy(false)
    if (error) setError(authErrorMessage(error))
    else setLinkSent(true)
  }

  return (
    <Modal title="Code oublié ?" onClose={onClose}>
      <form className="form" onSubmit={withPassword}>
        <p>Pour choisir un nouveau code parent, reconnecte-toi avec ton compte <strong>{me.user.email}</strong>.</p>
        <label className="field">
          <span className="field__label">Ton mot de passe</span>
          <input type="password" autoComplete="current-password" value={password} onChange={(e) => setPassword(e.target.value)} />
        </label>
        <button type="submit" className="btn" disabled={busy}>Valider et choisir un nouveau code</button>

        <div className="auth__or"><span>ou</span></div>
        {linkSent ? (
          <div className="banner banner--info">
            <p>✉️ Lien envoyé ! Ouvre-le sur <strong>cet appareil</strong>, puis touche le bouton ci-dessous (dans les 5 minutes).</p>
            <button type="button" className="btn btn--small" onClick={() => { setBusy(true); reset().finally(() => setBusy(false)) }} disabled={busy}>
              J'ai ouvert le lien
            </button>
          </div>
        ) : (
          <>
            <button type="button" className="btn btn--ghost" onClick={sendLink} disabled={busy}>✉️ Recevoir un lien par email</button>
            <button type="button" className="link-btn" onClick={() => { setBusy(true); reset().finally(() => setBusy(false)) }} disabled={busy}>
              J'ai ouvert un lien de connexion il y a moins de 5 minutes
            </button>
          </>
        )}
        {error && <p className="form__error" role="alert">{error}</p>}
      </form>
    </Modal>
  )
}
