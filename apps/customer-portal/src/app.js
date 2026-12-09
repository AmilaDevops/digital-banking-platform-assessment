// Minimal client: fetches public product data from the accounts API.
// No inline scripts anywhere so the CSP can stay at script-src 'self'.
import { formatRate } from './format.js';

const API = window.location.hostname.startsWith('www.')
  ? `https://api.${window.location.hostname.slice(4)}`
  : '';

async function loadProducts() {
  const list = document.getElementById('products');
  try {
    const res = await fetch(`${API}/api/accounts/v1/products`, { credentials: 'omit' });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const products = await res.json();
    list.replaceChildren(...products.map((p) => {
      const li = document.createElement('li');
      li.textContent = `${p.name} - ${formatRate(p.interestRate)}`;
      return li;
    }));
  } catch (err) {
    list.replaceChildren(Object.assign(document.createElement('li'), {
      textContent: 'Products are unavailable right now.',
    }));
    console.warn('product load failed', err);
  }
}

document.getElementById('build').textContent = document.documentElement.dataset.build || 'dev';
loadProducts();
