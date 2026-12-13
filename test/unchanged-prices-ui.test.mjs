// Deliveries to finish: produce booked at an unchanged price is listed without a tag button (14 Dec 2026). Synthetic data.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
function page() {
  const elements = new Map();
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, className: '', style: {}, dataset: {} }); return elements.get(id); };
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : null), setItem() {}, removeItem() {} },
    window: { scrollTo() {} }, navigator: {},
    document: { getElementById: el, querySelector: () => null, querySelectorAll: () => [], addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise,
    crypto: { randomUUID: () => 'x' }, fetch: async () => ({ ok: true, status: 200, json: async () => ({}) }),
  });
  vm.runInContext(script, ctx);
  return { run: s => vm.runInContext(s, ctx), app: () => el('app').innerHTML };
}
const CARD = (unchanged) => ({ source_id: 'SRC1', supplier: 'Supplier A', invoice_number: '100', invoice_date: '2026-12-14', practice: false,
  tasks: [{ id: 9, kind: 'tag', status: 'open', price_mode: 'apply_on_confirm', info: { name: 'Pumpkin – Jap', old: 4.35, new: 4.15, per: 'per kg' }, parts: [] }],
  boxes: [], ...(unchanged === undefined ? {} : { unchanged }) });

test('unchanged produce is listed with its price and no button', () => {
  const p = page();
  p.run(`DLV = ${JSON.stringify({ owner: false, staff: ['Fern'], cards: [CARD([{ name: 'Oranges – Valencia (Organic)', price: 6, per: 'per kg', stock_item_id: 1 }, { name: 'Salad <b>', price: 6.3, per: 'each', stock_item_id: 2 }])] })}; deliveryScreen('SRC1')`);
  const h = p.app();
  assert.match(h, /Booked — no price change/);
  const card = h.slice(h.indexOf('Booked — no price change'));
  const section = card.slice(0, card.indexOf('</div>'));
  assert.match(section, /Oranges – Valencia \(Organic\)<\/td><td><b>\$6\.00<\/b> per kg/);
  assert.match(section, /Salad &lt;b&gt;/);
  assert.doesNotMatch(section, /<button/);
  assert.match(h, /Change these shelf tags/);   // tag job still shown as before
});

test('no section when the list is empty or missing (older server)', () => {
  for (const u of [[], undefined]) {
    const p = page();
    p.run(`DLV = ${JSON.stringify({ owner: false, staff: [], cards: [CARD(u)] })}; deliveryScreen('SRC1')`);
    assert.doesNotMatch(p.app(), /Booked — no price change/);
  }
});

test('unchanged card sits straight under the shelf tags, above counts (Josh, 14 Dec)', () => {
  const p = page();
  const c = CARD([{ name: 'Oranges', price: 6, per: 'per kg', stock_item_id: 1 }]);
  c.tasks.push({ id: 10, kind: 'count', status: 'open', info: { description: 'Box of something', qty: 1, unit: 'EA', unit_price: 5 }, candidates: [] });
  p.run(`DLV = ${JSON.stringify({ owner: false, staff: [], cards: [c] })}; deliveryScreen('SRC1')`);
  const h = p.app();
  const tags = h.indexOf('Change these shelf tags'), booked = h.indexOf('Booked — no price change'), counts = h.indexOf('Count these boxes');
  assert.ok(tags >= 0 && tags < booked && booked < counts);
});
