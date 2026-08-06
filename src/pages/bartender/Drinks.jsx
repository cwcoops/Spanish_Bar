import { useState } from 'react'
import { useDrinksRealtime } from '../../hooks/useDrinksRealtime'
import { supabase } from '../../lib/supabaseClient'
import { CATEGORIES } from '../../lib/categories'
import Button from '../../components/Button'
import Modal from '../../components/Modal'

const EMPTY_FORM = { name: '', category: CATEGORIES[0].value, description: '', sold_out: false }

function DrinkForm({ initial, onCancel, onSave, saving }) {
  const [form, setForm] = useState(initial ?? EMPTY_FORM)

  return (
    <form
      onSubmit={(e) => {
        e.preventDefault()
        onSave(form)
      }}
      className="flex flex-col gap-4"
    >
      <label className="flex flex-col gap-2">
        <span className="text-sm font-semibold text-slate-600">Name</span>
        <input
          required
          type="text"
          value={form.name}
          onChange={(e) => setForm((f) => ({ ...f, name: e.target.value }))}
          className="min-h-[44px] rounded-xl border border-slate-200 p-3 text-base focus:border-sky-400 focus:outline-none focus:ring-2 focus:ring-sky-200"
        />
      </label>

      <label className="flex flex-col gap-2">
        <span className="text-sm font-semibold text-slate-600">Category</span>
        <select
          value={form.category}
          onChange={(e) => setForm((f) => ({ ...f, category: e.target.value }))}
          className="min-h-[44px] rounded-xl border border-slate-200 p-3 text-base focus:border-sky-400 focus:outline-none focus:ring-2 focus:ring-sky-200"
        >
          {CATEGORIES.map((c) => (
            <option key={c.value} value={c.value}>
              {c.label}
            </option>
          ))}
        </select>
      </label>

      <label className="flex flex-col gap-2">
        <span className="text-sm font-semibold text-slate-600">Description (optional)</span>
        <textarea
          value={form.description}
          onChange={(e) => setForm((f) => ({ ...f, description: e.target.value }))}
          rows={2}
          className="rounded-xl border border-slate-200 p-3 text-base focus:border-sky-400 focus:outline-none focus:ring-2 focus:ring-sky-200"
        />
      </label>

      <button
        type="button"
        onClick={() => setForm((f) => ({ ...f, sold_out: !f.sold_out }))}
        className="tap-highlight-none flex min-h-[44px] items-center justify-between rounded-xl border border-slate-200 px-3"
      >
        <span className="text-sm font-semibold text-slate-600">Sold out</span>
        <span
          className={`flex h-7 w-12 items-center rounded-full p-1 transition-colors ${
            form.sold_out ? 'justify-end bg-red-400' : 'justify-start bg-slate-200'
          }`}
        >
          <span className="h-5 w-5 rounded-full bg-white shadow" />
        </span>
      </button>

      <div className="mt-1 flex gap-3">
        <Button type="button" variant="secondary" onClick={onCancel} className="flex-1">
          Cancel
        </Button>
        <Button type="submit" disabled={saving || !form.name.trim()} className="flex-1">
          {saving ? 'Saving…' : 'Save'}
        </Button>
      </div>
    </form>
  )
}

export default function Drinks() {
  const { drinks, loading } = useDrinksRealtime()
  const [modal, setModal] = useState(null) // null | 'add' | drink object
  const [saving, setSaving] = useState(false)

  async function handleSave(form) {
    setSaving(true)
    const payload = {
      name: form.name.trim(),
      category: form.category,
      description: form.description.trim() || null,
      sold_out: form.sold_out,
    }

    const { error } =
      modal === 'add'
        ? await supabase.from('drinks').insert(payload)
        : await supabase.from('drinks').update(payload).eq('id', modal.id)

    setSaving(false)
    if (!error) setModal(null)
  }

  async function handleDelete(drink) {
    if (!window.confirm(`Delete "${drink.name}"? This can't be undone.`)) return
    await supabase.from('drinks').delete().eq('id', drink.id)
  }

  async function toggleSoldOut(drink) {
    await supabase.from('drinks').update({ sold_out: !drink.sold_out }).eq('id', drink.id)
  }

  return (
    <div className="flex flex-col gap-5 px-4 pt-2">
      <Button onClick={() => setModal('add')} className="w-full">
        + Add drink
      </Button>

      {loading && <p className="py-8 text-center text-slate-500">Loading drinks…</p>}

      {CATEGORIES.map((cat) => {
        const items = drinks.filter((d) => d.category === cat.value)
        if (items.length === 0) return null
        return (
          <section key={cat.value}>
            <h2 className="mb-2 text-sm font-bold uppercase tracking-wide text-slate-400">
              {cat.emoji} {cat.label}
            </h2>
            <div className="flex flex-col gap-2">
              {items.map((drink) => (
                <div key={drink.id} className="rounded-2xl bg-white p-4 shadow-soft">
                  <div className="flex items-start justify-between gap-3">
                    <div className="min-w-0">
                      <p
                        className={`font-semibold ${
                          drink.sold_out ? 'text-slate-400 line-through' : 'text-slate-800'
                        }`}
                      >
                        {drink.name}
                      </p>
                      {drink.description && (
                        <p className="mt-0.5 text-sm text-slate-500">{drink.description}</p>
                      )}
                    </div>
                    <div className="flex shrink-0 gap-1">
                      <button
                        type="button"
                        aria-label="Edit"
                        onClick={() => setModal(drink)}
                        className="tap-highlight-none flex h-11 w-11 items-center justify-center rounded-full text-sky-600 active:bg-sky-50"
                      >
                        ✏️
                      </button>
                      <button
                        type="button"
                        aria-label="Delete"
                        onClick={() => handleDelete(drink)}
                        className="tap-highlight-none flex h-11 w-11 items-center justify-center rounded-full text-red-500 active:bg-red-50"
                      >
                        🗑️
                      </button>
                    </div>
                  </div>

                  <button
                    type="button"
                    onClick={() => toggleSoldOut(drink)}
                    className={`tap-highlight-none mt-3 flex min-h-[40px] w-full items-center justify-center rounded-xl text-sm font-semibold ${
                      drink.sold_out ? 'bg-red-50 text-red-600' : 'bg-sky-50 text-sky-600'
                    }`}
                  >
                    {drink.sold_out ? 'Mark back in stock' : 'Mark sold out'}
                  </button>
                </div>
              ))}
            </div>
          </section>
        )
      })}

      {modal && (
        <Modal title={modal === 'add' ? 'Add drink' : 'Edit drink'} onClose={() => setModal(null)}>
          <DrinkForm
            initial={
              modal === 'add'
                ? undefined
                : {
                    name: modal.name,
                    category: modal.category,
                    description: modal.description ?? '',
                    sold_out: modal.sold_out,
                  }
            }
            onCancel={() => setModal(null)}
            onSave={handleSave}
            saving={saving}
          />
        </Modal>
      )}
    </div>
  )
}
