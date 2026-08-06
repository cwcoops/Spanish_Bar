import { useEffect } from 'react'
import { NavLink, Outlet, useNavigate } from 'react-router-dom'
import { PendingOrdersProvider, usePendingOrders } from '../../context/PendingOrdersContext'
import { unlockAudio } from '../../lib/sound'

const TABS = [
  { to: 'orders', label: 'Orders' },
  { to: 'drinks', label: 'Drinks' },
  { to: 'history', label: 'Order History' },
]

function TabBar() {
  const { count } = usePendingOrders()

  return (
    <nav className="fixed inset-x-0 bottom-0 z-10 border-t border-sky-100 bg-white/95 pb-safe-b backdrop-blur">
      <div className="mx-auto flex max-w-md">
        {TABS.map((tab) => (
          <NavLink
            key={tab.to}
            to={tab.to}
            className={({ isActive }) =>
              `tap-highlight-none relative flex min-h-[52px] flex-1 flex-col items-center justify-center gap-0.5 text-sm font-semibold ${
                isActive ? 'text-sky-600' : 'text-slate-400'
              }`
            }
          >
            <span className="relative">
              {tab.label}
              {tab.to === 'orders' && count > 0 && (
                <span className="absolute -right-4 -top-2 flex h-5 min-w-[20px] items-center justify-center rounded-full bg-red-500 px-1 text-xs font-bold text-white">
                  {count}
                </span>
              )}
            </span>
          </NavLink>
        ))}
      </div>
    </nav>
  )
}

function BartenderChrome() {
  const navigate = useNavigate()

  useEffect(() => {
    const unlock = () => unlockAudio()
    document.addEventListener('pointerdown', unlock, { once: true })
    return () => document.removeEventListener('pointerdown', unlock)
  }, [])

  return (
    <div className="min-h-dvh bg-sky-50 pb-24">
      <header className="flex items-center justify-between px-4 pb-2 pt-safe-t">
        <div>
          <p className="text-xs font-semibold uppercase tracking-widest text-sky-500">
            Cooper&apos;s Bar
          </p>
          <h1 className="text-xl font-bold text-slate-800">Bartender</h1>
        </div>
        <button
          type="button"
          onClick={() => navigate('/')}
          className="tap-highlight-none flex min-h-[44px] items-center rounded-xl px-3 text-sm font-semibold text-sky-600 active:bg-sky-100"
        >
          Exit
        </button>
      </header>

      <Outlet />
      <TabBar />
    </div>
  )
}

export default function BartenderLayout() {
  return (
    <PendingOrdersProvider>
      <BartenderChrome />
    </PendingOrdersProvider>
  )
}
