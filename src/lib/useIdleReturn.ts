import { useEffect } from 'react'
import { useNavigate } from 'react-router-dom'

/** Go back to the board after `ms` without any touch (shared family tablet). */
export function useIdleReturn(ms: number) {
  const navigate = useNavigate()
  useEffect(() => {
    let t = window.setTimeout(() => navigate('/'), ms)
    const reset = () => {
      window.clearTimeout(t)
      t = window.setTimeout(() => navigate('/'), ms)
    }
    const evs = ['pointerdown', 'keydown', 'scroll', 'wheel'] as const
    evs.forEach((e) => window.addEventListener(e, reset, { passive: true, capture: true }))
    return () => {
      window.clearTimeout(t)
      evs.forEach((e) => window.removeEventListener(e, reset, { capture: true }))
    }
  }, [navigate, ms])
}
