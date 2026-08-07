import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabaseClient'

// Reads the single bar_status row (siesta on/off) and stays live via
// realtime, so the warning on Home/Checkout and the toggle in the
// bartender header always agree, no refresh needed.
export function useBarStatus() {
  const [siesta, setSiesta] = useState(false)
  const [loading, setLoading] = useState(true)

  useEffect(() => {
    let isMounted = true

    async function load() {
      const { data, error } = await supabase
        .from('bar_status')
        .select('siesta')
        .eq('id', 1)
        .single()
      if (!isMounted) return
      if (!error && data) setSiesta(data.siesta)
      setLoading(false)
    }
    load()

    const channel = supabase
      .channel('bar-status-changes')
      .on(
        'postgres_changes',
        { event: 'UPDATE', schema: 'public', table: 'bar_status' },
        (payload) => {
          setSiesta(payload.new.siesta)
        }
      )
      .subscribe()

    return () => {
      isMounted = false
      supabase.removeChannel(channel)
    }
  }, [])

  return { siesta, loading }
}
