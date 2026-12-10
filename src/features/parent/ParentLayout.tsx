import { NavLink, Navigate, Route, Routes } from 'react-router-dom'
import { useParentSession } from './ParentSession'
import { TasksAdmin } from './TasksAdmin'
import { KidsAdmin } from './KidsAdmin'
import { RewardsAdmin } from './RewardsAdmin'
import { CategoriesAdmin } from './CategoriesAdmin'
import { FamilyPage } from './FamilyPage'
import { AdminPage } from './AdminPage'
import { useCurrentMe } from '../auth/AuthGate'

export function ParentLayout() {
  const { lock } = useParentSession()
  const me = useCurrentMe()
  return (
    <div className="parent">
      <header className="parent__banner">
        <span className="parent__title">🔓 Mode parent · {me.family?.name}</span>
        <button className="btn btn--small btn--ghost" onClick={lock} title="Quitter le mode parent et revenir au tableau">
          🔒 Verrouiller
        </button>
      </header>
      <nav className="parent__tabs" aria-label="Sections">
        <NavLink to="/parent/missions">🎯 Missions</NavLink>
        <NavLink to="/parent/enfants">👧 Enfants</NavLink>
        <NavLink to="/parent/boutique">🎁 Boutique</NavLink>
        <NavLink to="/parent/categories">🗂️ Catégories</NavLink>
        <NavLink to="/parent/famille">👨‍👩‍👧 Famille</NavLink>
        {me.super_admin && <NavLink to="/parent/admin">🛡️ Admin</NavLink>}
      </nav>
      <main className="parent__main">
        <Routes>
          <Route index element={<Navigate to="missions" replace />} />
          <Route path="missions" element={<TasksAdmin />} />
          <Route path="enfants" element={<KidsAdmin />} />
          <Route path="boutique" element={<RewardsAdmin />} />
          <Route path="categories" element={<CategoriesAdmin />} />
          <Route path="famille" element={<FamilyPage />} />
          <Route path="reglages" element={<Navigate to="/parent/famille" replace />} />
          <Route path="admin" element={<AdminPage />} />
          <Route path="*" element={<Navigate to="/parent/missions" replace />} />
        </Routes>
      </main>
    </div>
  )
}
