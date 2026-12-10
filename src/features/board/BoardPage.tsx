import { useEffect, useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { addDays, formatDay } from '../../lib/dates'
import { useBoard } from '../../lib/queries'
import type { BoardItem, BoardKid, BonusItem } from '../../lib/types'
import { useParentSession } from '../parent/ParentSession'
import { KidColumn } from './KidColumn'
import { useTick, type Tickable } from './useTick'
import { Modal } from '../../components/Modal'
import { UnlockPad } from '../parent/ParentGate'

export function BoardPage() {
  const [params, setParams] = useSearchParams()
  const date = params.get('date') ?? 'today'
  const board = useBoard(date)
  const { pin, lock } = useParentSession()
  // Tapping a mission on another day while locked asks for the PIN here, then applies the tap,
  // and the board stays on that day in parent mode.
  const [askPin, setAskPin] = useState<{ kid: BoardKid; item: Tickable } | null>(null)
  const { toggle, fixDay, busy } = useTick(board.data, (kid, item) => setAskPin({ kid, item }))
  const [phoneKid, setPhoneKid] = useState<string | null>(null)

  const b = board.data
  const go = (delta: number) => {
    if (!b) return
    const next = addDays(b.date, delta)
    setParams(next === b.today ? {} : { date: next })
  }

  // If the stored date is today, drop the param so the board follows midnight.
  useEffect(() => {
    if (b && date !== 'today' && b.date === b.today) setParams({}, { replace: true })
  }, [b, date, setParams])

  const kids = b?.kids ?? []
  const selected = kids.find((k) => k.id === phoneKid) ?? kids[0]

  const onTap = (kid: BoardKid, item: BoardItem | BonusItem, el: HTMLElement | null) => toggle(kid, item, el)

  return (
    <div className="board">
      <header className="board__head">
        <div className="daynav">
          <button className="icon-btn daynav__btn" onClick={() => go(-1)} aria-label="Jour précédent" disabled={!b}>◀</button>
          <div className="daynav__label">
            <h1 className="daynav__date">{b ? formatDay(b.date) : '…'}</h1>
            {b && !b.is_today && (
              <button className="daynav__today" onClick={() => setParams({})}>
                <span aria-hidden="true">📅</span> Revenir à aujourd'hui
              </button>
            )}
            {b?.is_today && <span className="daynav__badge">Aujourd'hui</span>}
          </div>
          <button className="icon-btn daynav__btn" onClick={() => go(1)} aria-label="Jour suivant" disabled={!b}>▶</button>
        </div>
        <div className="board__actions">
          <Link to="/boutique" className="shopbtn" aria-label="La boutique">
            <span className="shopbtn__icon" aria-hidden="true">🎁</span>
            <span className="shopbtn__label">Boutique</span>
          </Link>
          <Link to="/parent" className="lock-btn lock-btn--inline" aria-label="Mode parent">
            {pin ? '🔓' : '🔒'}
          </Link>
        </div>
      </header>

      {pin && (
        <div className="parent-strip" role="status">
          <span className="parent-strip__text">🔓 <strong>Mode parent actif</strong> · touche une mission pour la cocher ou la décocher, n'importe quel jour</span>
          <span className="parent-strip__actions">
            <Link to="/parent" className="btn btn--small btn--ghost">⚙️ Retour au mode parent</Link>
            <button className="btn btn--small" onClick={lock}>🔒 Verrouiller</button>
          </span>
        </div>
      )}
      {b && !b.is_today && !pin && (
        <p className="banner banner--info board__banner">👀 Tu regardes un autre jour. Tu peux cocher seulement aujourd'hui. (Parents : touche une mission pour corriger.)</p>
      )}
      {board.isError && b && <p className="banner banner--warn board__banner">📡 Pas de connexion : voici la dernière version connue.</p>}

      {board.isPending ? (
        <div className="board__cols">{[0, 1].map((i) => <div key={i} className="kidcol kidcol--skeleton" />)}</div>
      ) : board.isError && !b ? (
        <div className="empty">
          <p className="empty__emoji">😕</p>
          <p>Impossible de charger le tableau.</p>
          <button className="btn" onClick={() => board.refetch()}>Réessayer</button>
        </div>
      ) : kids.length === 0 ? (
        <div className="empty">
          <p className="empty__emoji">👨‍👩‍👧‍👦</p>
          <p>Ajoute tes enfants dans le mode parent 🔒 → 👧 Enfants</p>
          <Link className="btn" to="/parent/enfants">Ajouter un enfant</Link>
        </div>
      ) : (
        <>
          {kids.length > 1 && (
            <nav className="kidpicker" aria-label="Choisir un enfant">
              {kids.map((k) => (
                <button key={k.id} className={`kidpicker__chip c-${k.color} ${selected?.id === k.id ? 'is-on' : ''}`} onClick={() => setPhoneKid(k.id)}>
                  <span aria-hidden="true">{k.emoji}</span> {k.name}
                </button>
              ))}
            </nav>
          )}
          <div className={`board__cols board__cols--${Math.min(kids.length, 4)}`}>
            {kids.map((k, i) => (
              <div key={k.id} className={`board__col ${selected?.id === k.id ? 'is-selected' : ''}`}>
                <KidColumn kid={k} board={b!} index={i} busy={busy} onTap={onTap} />
              </div>
            ))}
          </div>
        </>
      )}

      {askPin && (
        <Modal title="Corriger ce jour" onClose={() => setAskPin(null)}>
          <UnlockPad
            subtitle={`Code parent pour ${askPin.item.status ? 'décocher' : 'cocher'} « ${askPin.item.name} » (${askPin.kid.name})`}
            onUnlocked={(code) => {
              const { kid, item } = askPin
              setAskPin(null)
              fixDay(code, kid, item)
            }}
          />
        </Modal>
      )}
    </div>
  )
}
