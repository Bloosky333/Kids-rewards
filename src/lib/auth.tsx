import { createContext, useContext, useEffect, useState, type ReactNode } from 'react'
import type { Session } from '@supabase/supabase-js'
import { useQueryClient } from '@tanstack/react-query'
import { supabase } from './supabase'

interface AuthState {
  /** undefined while the stored session is being read. */
  session: Session | null | undefined
}

const Ctx = createContext<AuthState>({ session: undefined })
const LAST_USER = 'kids-rewards-last-user'

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null | undefined>(undefined)
  const qc = useQueryClient()

  useEffect(() => {
    const apply = (s: Session | null) => {
      // Cached lists belong to one family: drop them when another account (or nobody) signs in.
      const uid = s?.user.id ?? ''
      if (localStorage.getItem(LAST_USER) !== uid) {
        qc.clear()
        localStorage.setItem(LAST_USER, uid)
      }
      setSession(s)
    }
    supabase.auth.getSession().then(({ data }) => apply(data.session))
    const { data } = supabase.auth.onAuthStateChange((_event, s) => apply(s))
    return () => data.subscription.unsubscribe()
  }, [qc])

  return <Ctx.Provider value={{ session }}>{children}</Ctx.Provider>
}

export const useAuth = () => useContext(Ctx)

export async function signOut() {
  await supabase.auth.signOut({ scope: 'local' })
}

/** French messages for Supabase Auth errors. */
export function authErrorMessage(e: { code?: string; status?: number; message?: string } | null | undefined): string {
  if (!e) return ''
  switch (e.code) {
    case 'invalid_credentials':
      return 'Email ou mot de passe incorrect'
    case 'otp_disabled':
    case 'signup_disabled':
    case 'user_not_found':
      return "Cet email n'a pas d'invitation. L'app est sur invitation seulement."
    case 'over_email_send_rate_limit':
    case 'over_request_rate_limit':
      return "Trop d'emails envoyés. Réessaie dans un moment, ou connecte-toi avec ton mot de passe."
    case 'weak_password':
      return 'Mot de passe trop faible : au moins 8 caractères, mélange lettres et chiffres.'
    case 'same_password':
      return "C'est déjà ton mot de passe actuel."
    case 'email_address_invalid':
    case 'validation_failed':
      return 'Vérifie ton adresse email.'
    case 'otp_expired':
      return 'Ce lien a expiré. Demande un nouveau lien.'
  }
  if (e.status === 429) return "Trop d'essais. Réessaie dans un moment."
  if (!e.status || e.status >= 500) return 'Oups, problème de connexion. Réessaie !'
  return e.message ?? 'Erreur inconnue'
}
