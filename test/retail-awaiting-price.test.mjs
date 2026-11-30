// Retail products waiting for a price on Josh's screen (30 Nov 2026).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];

// Minimal HTML attribute decoder, to check what the browser would actually run from onclick="...".
const decodeAttr = s => s.replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
const onclicks = h => [...h.matchAll(/onclick="([^"]*)"/g)].map(m => decodeAttr(m[1]));

function app(routes = {}) {
  const els = new Map(), reqs = [];
  const el = id => { if (!els.has(id)) els.set(id, { value: '', innerHTML: '', className: '', insertAdjacentHTML(_, h) { this.innerHTML = h + this.innerHTML; } }); return els.get(id); };
  let gate = null;
  const ctx = vm.createContext({
    location: { hash: '' }, localStorage: { getItem: () => 'a'.repeat(48) }, window: { scrollTo() {} },
    document: { getElementById: el, addEventListener() {}, querySelector: () => null },
    fetch: async (url, o) => {
      const path = url.replace(/^.*delivery-app/, '');
      reqs.push(path);
      const h = Object.entries(routes).find(([k]) => path === k || path.startsWith(k + '?'));
      const res = h ? await h[1](path) : { owner: false, items: [], staff: [], cards: [], recent: [], months: [] };
      if (res && res.__status) return { ok: false, status: res.__status, json: async () => res.body || {} };
      return { ok: true, status: 200, json: async () => res };
    },
    setTimeout: () => 0, clearTimeout() {}, history: { replaceState() {} }, encodeURIComponent, Date, JSON, String,
  });
  vm.runInContext(script, ctx);
  return { ctx, el, els, reqs };
}
const settle = async (n = 4) => { for (let i = 0; i < n; i++) await new Promise(r => setImmediate(r)); };


const RETAIL = [
  { stock_item_id: 1, name: 'VPC - Christmas Pudding <500g>', department: 'Grocer', state: 'no_price', supplier: 'Gourmet Brands',
    last_cost_ex: 179.7, last_unit: null, last_delivery: '2026-11-25', first_delivery: '2026-11-25' },
  { stock_item_id: 2, name: 'Cherry Tree - Beef Mince', department: 'Grocer', state: 'no_price', supplier: 'Cherry Tree Organics',
    last_cost_ex: 28.61, last_unit: 'kg', last_delivery: '2026-11-25', first_delivery: '2026-10-07' },
  { stock_item_id: 3, name: 'Otway Kitchen - Apricot Jam 270g', department: 'Grocer', state: 'not_in_square', supplier: "Otway's Kitchen",
    last_cost_ex: null, last_unit: null, last_delivery: '2026-10-29', first_delivery: '2026-10-29' },
];
const base = { '/owner/needs': async () => [], '/owner/awaiting': async () => [] };

test('retail products with no price and with no Square link are listed in their own sections', async () => {
  const { ctx, el, reqs } = app({ ...base, '/owner/awaiting-retail': async () => RETAIL });
  await settle();
  await vm.runInContext('needsScreen()', ctx); await settle();
  const h = el('app').innerHTML;
  assert.ok(reqs.includes('/owner/awaiting-retail'));
  assert.match(h, /Retail in Square with no price/);
  assert.match(h, /Retail not linked to a Square product/);
  assert.match(h, /Christmas Pudding &lt;500g&gt;/);            // escaped
  assert.match(h, /Otway&#39;s Kitchen/);
  assert.match(h, /\$28\.61 \/ kg/);
  assert.match(h, /\$179\.70/);
  assert.doesNotMatch(h, /Nothing waiting/);
  // each product sits under its own heading
  assert.ok(h.indexOf('Beef Mince') < h.indexOf('not linked'));
  assert.ok(h.indexOf('Apricot Jam') > h.indexOf('not linked'));
});

test('no retail rows and nothing else: "Nothing waiting."', async () => {
  const { ctx, el } = app({ ...base, '/owner/awaiting-retail': async () => [] });
  await settle();
  await vm.runInContext('needsScreen()', ctx); await settle();
  assert.match(el('app').innerHTML, /Nothing waiting/);
  assert.doesNotMatch(el('app').innerHTML, /Retail/);
});

test('a failed retail load keeps the rest of the screen and says so (never "Nothing waiting")', async () => {
  const { ctx, el } = app({ ...base,
    '/owner/awaiting': async () => [{ line_id: 9, supplier: 'S', item: 'Old new-stock item', variation: 'Regular', unit_cost_ex: 2, days_waiting: 1 }],
    '/owner/awaiting-retail': async () => ({ __status: 404, body: { error: 'not found' } }) });
  await settle();
  await vm.runInContext('needsScreen()', ctx); await settle();
  const h = el('app').innerHTML;
  assert.match(h, /Old new-stock item/);
  assert.match(h, /Couldn't load retail products waiting for a price/);
  const { ctx: c2, el: e2 } = app({ ...base, '/owner/awaiting-retail': async () => ({ __status: 500, body: {} }) });
  await settle();
  await vm.runInContext('needsScreen()', c2); await settle();
  assert.doesNotMatch(e2('app').innerHTML, /Nothing waiting/);
});
