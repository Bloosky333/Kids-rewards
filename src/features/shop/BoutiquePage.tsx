import { Link } from 'react-router-dom'
import { KID_SPACE_IDLE_MS } from '../../lib/constants'
import { useIdleReturn } from '../../lib/useIdleReturn'
import { ShopPage } from '../kids/ShopPage'

/** Full-screen Boutique opened from the board's 🎁 button. */
export function BoutiquePage() {
  useIdleReturn(KID_SPACE_IDLE_MS)
  return (
    <div className="boutique">
      <header className="boutique__head">
        <Link to="/" className="backbtn" aria-label="Retour au tableau de la famille">
          <span className="backbtn__icon" aria-hidden="true">🏠</span>
          <span className="backbtn__label">Tableau</span>
        </Link>
      </header>
      <main className="boutique__main">
        <ShopPage />
      </main>
    </div>
  )
}
