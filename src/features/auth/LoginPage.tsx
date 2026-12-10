import { useState, type FormEvent } from 'react'
import { authErrorMessage } from '../../lib/auth'
import { errorMessage, requestInviteLink } from '../../lib/api'
import { appUrl, supabase } from '../../lib/supabase'

/** Error carried back in the URL by an email link that no longer works (e.g. #error_code=otp_expired). */
function linkError(): string | null {
  const params = new URLSearchParams(window.location.hash.slice(1) || window.location.search.slice(1))
  const code = params.get('error_code')
  if (!code) return null
  return code === 'otp_expired'
    ? "Ce lien a expiré ou a déjà servi (un lien email ne marche qu'un temps limité). Tape ton email ci-dessous et touche « Recevoir un lien de connexion » : on t'en envoie un nouveau, même pour une invitation."
    : authErrorMessage({ code, message: params.get('error_description') ?? undefined, status: 400 })
}

export function LoginPage() {
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(linkError)
  const [info, setInfo] = useState<string | null>(null)

  const run = async (fn: () => Promise<void>) => {
    setBusy(true)
    setError(null)
    setInfo(null)
    try {
      await fn()
    } finally {
      setBusy(false)
    }
  }

  const sendLink = () =>
    run(async () => {
      if (!email.trim()) return setError('Tape ton email')
      const { error } = await supabase.auth.signInWithOtp({
        email: email.trim(),
        options: { shouldCreateUser: false, emailRedirectTo: appUrl('/') },
      })
      if (!error) return setInfo('Lien envoyé ! Ouvre ton email sur cet appareil et touche le lien. ✉️')
      // Invited but never opened the invite: Supabase refuses magic links until then, so send the invite again.
      if (['otp_disabled', 'signup_disabled', 'user_not_found'].includes(error.code ?? '')) {
        const res = await requestInviteLink(email.trim())
        if (res.ok && res.data.sent)
          return setInfo("Ton invitation n'était pas encore ouverte : on te l'a renvoyée. Ouvre l'email « invitation » et touche le lien. ✉️")
        if (!res.ok) return setError(errorMessage(res))
      }
      setError(authErrorMessage(error))
    })

  const signIn = (e: FormEvent) => {
    e.preventDefault()
    run(async () => {
      if (!email.trim() || !password) return setError('Tape ton email et ton mot de passe')
      const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password })
      if (error) setError(authErrorMessage(error))
    })
  }

  const forgot = () =>
    run(async () => {
      if (!email.trim()) return setError("Tape d'abord ton email")
      const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), { redirectTo: appUrl('/nouveau-mot-de-passe') })
      if (error) setError(authErrorMessage(error))
      else setInfo('Si ce compte existe, un email pour choisir un nouveau mot de passe arrive. ✉️')
    })

  return (
    <div className="gate">
      <form className="auth glass" onSubmit={signIn} aria-label="Connexion">
        <p className="auth__logo" aria-hidden="true">🎯🎁</p>
        <h1 className="auth__title">Missions &amp; Boutique</h1>
        <p className="muted auth__sub">Connecte-toi pour ouvrir le tableau de ta famille.</p>

        <label className="field">
          <span className="field__label">Email</span>
          <input type="email" autoComplete="email" inputMode="email" value={email}
            onChange={(e) => setEmail(e.target.value)} placeholder="toi@exemple.be" required />
        </label>
        <button type="button" className="btn btn--ghost auth__wide" onClick={sendLink} disabled={busy}>
          ✉️ Recevoir un lien de connexion
        </button>

        <div className="auth__or"><span>ou</span></div>

        <label className="field">
          <span className="field__label">Mot de passe</span>
          <input type="password" autoComplete="current-password" value={password} onChange={(e) => setPassword(e.target.value)} />
        </label>
        <button type="submit" className="btn auth__wide" disabled={busy}>Se connecter</button>
        <button type="button" className="link-btn" onClick={forgot} disabled={busy}>Mot de passe oublié ?</button>

        {error && <p className="form__error" role="alert">{error}</p>}
        {info && <p className="banner banner--info" role="status">{info}</p>}

        <p className="auth__hint">
          📱 Sur la tablette, utilise plutôt le mot de passe : le lien s'ouvre dans l'app où tu lis tes emails.
          <br />🔐 L'app est sur invitation seulement.
        </p>
      </form>
    </div>
  )
}
