import { createContext, useContext, type ReactNode } from 'react'
import { Navigate, Route, Routes, useLocation } from 'react-router-dom'
import { signOut, useAuth } from '../../lib/auth'
import { useMe } from '../../lib/queries'
import type { MyStatus } from '../../lib/types'
import { LoginPage } from './LoginPage'
import { NewPasswordPage, Splash, StatusScreen, WelcomePage } from './AccountScreens'

const MeCtx = createContext<MyStatus | null>(null)

/** The signed-in account of a family member (only inside the app, after the gate). */
export function useCurrentMe(): MyStatus {
  const me = useContext(MeCtx)
  if (!me) throw new Error('useCurrentMe outside AuthGate')
  return me
}

/**
 * Decides what this device shows (SPEC-accounts.md §4):
 * signed out → login; reset link → new password; invited → welcome;
 * no family / disabled / expired invite → status screen; member → the app.
 */
export function AuthGate({ children }: { children: ReactNode }) {
  const { session } = useAuth()
  const { pathname } = useLocation()

  if (session === undefined) return <Splash />
  if (!session) {
    return (
      <Routes>
        <Route path="connexion" element={<LoginPage />} />
        <Route path="*" element={<Navigate to="/connexion" replace />} />
      </Routes>
    )
  }
  if (pathname === '/nouveau-mot-de-passe') return <NewPasswordPage />
  return <Member userId={session.user.id}>{children}</Member>
}

function Member({ userId, children }: { userId: string; children: ReactNode }) {
  const me = useMe(userId)
  const { pathname } = useLocation()

  if (me.isPending) return <Splash />
  if (!me.data) {
    return (
      <Splash>
        <div className="empty">
          <p className="empty__emoji">📡</p>
          <p>Impossible de vérifier ton compte.</p>
          <button className="btn" onClick={() => me.refetch()}>Réessayer</button>
          <p><button className="link-btn" onClick={() => signOut()}>Se déconnecter</button></p>
        </div>
      </Splash>
    )
  }
  switch (me.data.state) {
    case 'ok':
      if (pathname === '/connexion' || pathname === '/invitation') return <Navigate to="/" replace />
      return <MeCtx.Provider value={me.data}>{children}</MeCtx.Provider>
    case 'invited':
      return <WelcomePage me={me.data} />
    case 'signed_out':
      return <Splash />
    default:
      return <StatusScreen me={me.data} />
  }
}
