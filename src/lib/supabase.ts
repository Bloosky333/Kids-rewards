import { createClient } from '@supabase/supabase-js'

const url = import.meta.env.VITE_SUPABASE_URL as string
const key = import.meta.env.VITE_SUPABASE_ANON_KEY as string

/**
 * Signed-in sessions are kept in localStorage and refreshed automatically, so the family
 * tablet and parents' phones stay signed in until someone signs out (SPEC-accounts.md §5.3).
 * Email links (invite, magic link, password reset) put the session in the URL: detectSessionInUrl reads it.
 */
export const supabase = createClient(url, key, {
  db: { schema: 'kids_rewards' },
  auth: {
    persistSession: true,
    autoRefreshToken: true,
    detectSessionInUrl: true,
    storageKey: 'kids-rewards-auth',
  },
})

/** Where email links send people back to (must be in Supabase Auth's allowed redirect URLs). */
export const appUrl = (path = '/') => window.location.origin + path
