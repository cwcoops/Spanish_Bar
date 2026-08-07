export const CATEGORIES = [
  { value: 'fizzy_drinks', label: 'Fizzy Drinks', emoji: '🥤' },
  { value: 'beers', label: 'Beers', emoji: '🍺' },
  { value: 'juices', label: 'Juices', emoji: '🧃' },
  { value: 'wine', label: 'Wine', emoji: '🍷' },
  { value: 'water', label: 'Water', emoji: '💧' },
  { value: 'combos', label: 'Combos', emoji: '🍹' },
  { value: 'snacks', label: 'Snacks', emoji: '🍿' },
  { value: 'ice_cream', label: 'Ice Cream', emoji: '🍦' },
  { value: 'other', label: 'Other', emoji: '✨' },
]

export function categoryLabel(value) {
  return CATEGORIES.find((c) => c.value === value)?.label ?? value
}
