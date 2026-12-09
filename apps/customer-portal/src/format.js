export function formatRate(rate) {
  const n = Number.parseFloat(rate);
  if (Number.isNaN(n)) return 'n/a';
  return `${n.toFixed(2)}% p.a.`;
}
