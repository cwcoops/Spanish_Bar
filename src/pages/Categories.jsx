import { useNavigate } from 'react-router-dom'
import PageHeader from '../components/PageHeader'
import { CATEGORIES } from '../lib/categories'

export default function Categories() {
  const navigate = useNavigate()

  return (
    <div className="min-h-dvh bg-sky-50 pb-safe-b">
      <PageHeader title="What are you after?" onBack={() => navigate('/')} />

      <div className="grid grid-cols-2 gap-4 px-4 pt-4">
        {CATEGORIES.map((cat) => (
          <button
            key={cat.value}
            type="button"
            onClick={() => navigate(`/order/${cat.value}`)}
            className="tap-highlight-none flex min-h-[120px] flex-col items-center justify-center gap-2 rounded-2xl bg-white p-4 text-center shadow-soft active:bg-sky-100"
          >
            <span className="text-4xl">{cat.emoji}</span>
            <span className="text-base font-semibold text-slate-700">{cat.label}</span>
          </button>
        ))}
      </div>
    </div>
  )
}
