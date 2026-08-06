import { useEffect, useState } from 'react'
import { supabase } from '../../lib/supabaseClient'
import { priorityLabel } from '../../lib/priority'

function formatTime(iso) {
  return new Date(iso).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
}

function durationMinutes(order) {
  return Math.max(
    0,
    Math.round((new Date(order.completed_at) - new Date(order.created_at)) / 60000)
  )
}

export default function OrderHistory() {
  const [orders, setOrders] = useState([])
  const [loading, setLoading] = useState(true)

  useEffect(() => {
    let isMounted = true

    async function load() {
      const { data, error } = await supabase
        .from('orders')
        .select('*')
        .eq('status', 'completed')
        .order('completed_at', { ascending: false })
      if (!isMounted) return
      if (!error) setOrders(data ?? [])
      setLoading(false)
    }
    load()

    const channel = supabase
      .channel('order-history-changes')
      .on(
        'postgres_changes',
        { event: 'UPDATE', schema: 'public', table: 'orders' },
        (payload) => {
          if (payload.new.status !== 'completed') return
          setOrders((current) => {
            if (current.some((o) => o.id === payload.new.id)) {
              return current.map((o) => (o.id === payload.new.id ? payload.new : o))
            }
            return [payload.new, ...current]
          })
        }
      )
      .subscribe()

    return () => {
      isMounted = false
      supabase.removeChannel(channel)
    }
  }, [])

  const average =
    orders.length > 0
      ? Math.round(orders.reduce((sum, o) => sum + durationMinutes(o), 0) / orders.length)
      : null

  return (
    <div className="flex flex-col gap-3 px-4 pt-2">
      <div className="rounded-2xl bg-white p-4 text-center shadow-soft">
        <p className="text-sm font-semibold uppercase tracking-wide text-slate-400">
          Average completion time
        </p>
        <p className="mt-1 text-3xl font-extrabold text-sky-600">
          {average === null ? '—' : `${average} min`}
        </p>
      </div>

      {loading && <p className="py-8 text-center text-slate-500">Loading history…</p>}

      {!loading && orders.length === 0 && (
        <p className="rounded-2xl bg-white p-6 text-center text-slate-500 shadow-soft">
          No completed orders yet.
        </p>
      )}

      {orders.map((order) => (
        <div key={order.id} className="rounded-2xl bg-white p-4 shadow-soft">
          <div className="flex items-start justify-between gap-2">
            <div>
              <p className="font-bold text-slate-800">{order.customer_name}</p>
              <p className="text-sm text-slate-500">{priorityLabel(order.priority)}</p>
            </div>
            <p className="shrink-0 text-sm font-semibold text-sky-600">
              {durationMinutes(order)} min
            </p>
          </div>

          <ul className="mt-2 flex flex-col gap-1">
            {order.items.map((item, i) => (
              <li key={i} className="flex justify-between text-slate-700">
                <span>{item.name}</span>
                <span className="font-semibold">×{item.quantity}</span>
              </li>
            ))}
          </ul>

          <p className="mt-2 text-xs text-slate-400">
            Ordered {formatTime(order.created_at)} · Completed {formatTime(order.completed_at)}
          </p>
        </div>
      ))}
    </div>
  )
}
