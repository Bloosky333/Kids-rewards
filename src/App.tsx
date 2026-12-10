import { Navigate, Route, Routes } from 'react-router-dom'
import { BoardPage } from './features/board/BoardPage'
import { BoutiquePage } from './features/shop/BoutiquePage'
import { ParentGate } from './features/parent/ParentGate'
import { ParentSessionProvider } from './features/parent/ParentSession'
import { AuthGate } from './features/auth/AuthGate'
import { AuthProvider } from './lib/auth'

export default function App() {
  return (
    <AuthProvider>
      <div className="bg" aria-hidden="true">
        <span className="bg__blob bg__blob--1" />
        <span className="bg__blob bg__blob--2" />
        <span className="bg__blob bg__blob--3" />
      </div>
      <AuthGate>
        <ParentSessionProvider>
          <Routes>
            <Route index element={<BoardPage />} />
            <Route path="boutique" element={<BoutiquePage />} />
            <Route path="enfant/*" element={<Navigate to="/" replace />} />
            <Route path="parent/*" element={<ParentGate />} />
            <Route path="*" element={<Navigate to="/" replace />} />
          </Routes>
        </ParentSessionProvider>
      </AuthGate>
    </AuthProvider>
  )
}
