// Owner Item sales screen, v51 (17 Dec 2026): Melbourne "as of" time from the last good Square sync, stale/unknown warnings,
// "No data" weeks (never 0), discontinued sizes, weekly average and change, and the advisory stock/order estimate. Synthetic data.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

// Item sales lives in the page's second script block (after the Help panel), so load both, in order.
const scripts = [...readFileSync(new URL('../index.html', import.meta.url), 'utf8').matchAll(/<script>([\s\S]*?)<\/script>/g)].map(m => m[1]);

function page(body, status = 200) {
  const elements = new Map();
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', focus() {}, style: {}, dataset: {}, hidden: false, classList: { toggle() {}, add() {}, remove() {}, contains: () => false }, setAttribute() {}, removeAttribute() {}, addEventListener() {}, querySelectorAll: () => [] }); return elements.get(id); };
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : k === 'pd_owner' ? 'e'.repeat(48) : null), setItem() {} },
    window: { scrollTo() {} }, navigator: {},
    document: { getElementById: el, querySelector: () => null, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise, crypto: { randomUUID: () => 'x' },
    fetch: async () => ({ ok: status < 300, status, json: async () => structuredClone(body) }),
  });
  for (const s of scripts) vm.runInContext(s, ctx);
  vm.runInContext('TAB="josh"; OWNER_OK=true;', ctx);
  return { run: s => vm.runInContext(s, ctx), app: () => el('app').innerHTML };
}

const FIG = (u, extra = {}) => ({ from: '2026-12-11', to: '2026-12-17', units: u, orders: 2, gross_cents: 1000, discount_cents: 0, net_cents: 1000, gst_cents: 91, ...extra });
const BASE = { ok: true, stock_item_id: 1, name: 'Test oats', linked: true, money: true, today: '2026-12-17',
  data_to: '2026-12-17T03:30:00Z', coverage: 'ok', today_included: true, data_from: '2026-11-01', variations: 2, refunds_included: false,
  history: { live_sizes: 1, discontinued_included: 1, relinked_excluded: 0, incomplete: true },
  last_7: FIG(15), last_28: FIG(57, { partial_history: false }), avg_weekly_units: 14, prev_avg_weekly_units: 10, change_pct: 40, comparison_available: true,
  weeks: [{ from: '2026-10-26', to: '2026-11-01', units: null, no_data: true }, ...Array.from({ length: 7 }, (_, i) => FIG(i * 2, { partial_history: i === 0 }))],
  by_size: [{ size: '500g', discontinued: false, ...FIG(53) }, { size: '2kg', discontinued: true, ...FIG(4) }],
  estimate: { advisory: true, reasons: [], days_left_available: true, order_available: true, unit: 'each', on_hand: 4, daily_units: 2, days_left: 2,
    supplier: 'Dry Co', next_delivery: '2026-12-19', covers_to: '2026-12-22', suggested_qty: 6 } };

test('as-of line is the Melbourne date and time of the last good sync, not "Today up to"', async () => {
  const p = page(BASE); await p.run('itemSalesShow(1,"oats")');
  const h = p.app();
  assert.match(h, /Square sales up to Thu,? 17 Dec,? 2:30\s?pm/);
  assert.doesNotMatch(h, /Today included/);
  assert.match(h, /before refunds/);
});

test('stale and unknown coverage show a warning', async () => {
  const s = page({ ...BASE, coverage: 'stale', today_included: false, data_to: '2026-12-16T03:30:00Z' }); await s.run('itemSalesShow(1)');
  assert.match(s.app(), /class="warn"[^>]*>Square sales last synced Wed,? 16 Dec/);
  const u = page({ ...BASE, coverage: undefined }); await u.run('itemSalesShow(1)');
  assert.match(u.app(), /Not sure how up to date/);
});

test('a week with no data says "No data", never 0; partial rows are starred and explained', async () => {
  const p = page(BASE); await p.run('itemSalesShow(1)');
  const h = p.app();
  assert.match(h, /26 Oct<\/span><span[^>]*class="muted">No data</);
  assert.match(h, /History is incomplete \(Square sales start 1 Nov\)/);
  assert.match(h, /Includes 1 size no longer sold in Square/);
  assert.match(h, /2kg <span class="muted">\(no longer sold\)/);
});

test('weekly average and comparable change are shown; missing average explains why', async () => {
  const p = page(BASE); await p.run('itemSalesShow(1)');
  assert.match(p.app(), /Average <b>14<\/b> a week over the last 4 full weeks, up 40% on the 4 weeks before \(10 a week\)/);
  const q = page({ ...BASE, avg_weekly_units: null, prev_avg_weekly_units: null, change_pct: null }); await q.run('itemSalesShow(1)');
  assert.match(q.app(), /Weekly average: not available yet/);
});

test('estimate: days left and suggested order when reliable, plain reasons when not, always advisory', async () => {
  const p = page(BASE); await p.run('itemSalesShow(1)');
  assert.match(p.app(), /About <b>2 days<\/b> of stock left \(4 on hand, about 2 a day\)/);
  assert.match(p.app(), /Suggested order from Dry Co: <b>6<\/b>/);
  assert.match(p.app(), /Nothing is ordered and stock isn’t changed/);
  const n = page({ ...BASE, estimate: { advisory: true, reasons: ['purchase_only', 'stock_unreliable'], days_left_available: false, order_available: false } });
  await n.run('itemSalesShow(1)');
  assert.match(n.app(), /Days of stock left: not available/);
  assert.match(n.app(), /Suggested order: not available/);
  assert.match(n.app(), /tracked by purchases only/);
  const none = page({ ...BASE, estimate: null }); await none.run('itemSalesShow(1)');
  assert.doesNotMatch(none.app(), /Stock and ordering/);
});

test('missing figures show — and Missing, never $0 or 0; a real 0 stays 0', async () => {
  const miss = { from: '2026-12-11', to: '2026-12-17', units: null, missing: true, orders: null, gross_cents: null, discount_cents: null, net_cents: null, gst_cents: null };
  const p = page({ ...BASE, last_28: miss, last_7: FIG(0, { net_cents: 0, discount_cents: 0 }),
    weeks: [{ ...miss, from: '2026-12-01' }, FIG(0)], by_size: [{ size: '1kg', discontinued: false, ...miss }],
    avg_weekly_units: null, change_pct: 12, prev_avg_weekly_units: null,
    estimate: { advisory: true, reasons: [], days_left_available: true, order_available: true, on_hand: null, daily_units: 2, days_left: null, suggested_qty: null } });
  await p.run('itemSalesShow(1)');
  const h = p.app();
  assert.match(h, /<td>28 days<\/td><td style="text-align:right">—<\/td><td style="text-align:right">—<\/td><td style="text-align:right">—<\/td>/);
  assert.match(h, /<td>7 days<\/td><td style="text-align:right">0<\/td><td style="text-align:right">\$0\.00<\/td>/);
  assert.match(h, /28 days: gross — · GST — · sales count missing/);
  assert.match(h, /class="muted">Missing</);
  assert.match(h, /<td>1kg<\/td><td style="text-align:right">—</);
  assert.match(h, /missing, not zero/);
  assert.match(h, /Weekly average: not available yet/);
  assert.match(h, /Days of stock left: not available/); assert.match(h, /Suggested order: not available/);
});

test('fresh produce and unknown lead time explain themselves; unknown reasons still block', async () => {
  const p = page({ ...BASE, estimate: { advisory: true, reasons: ['manual_fresh', 'lead_time_unknown', 'something_new'], days_left_available: true, order_available: false, on_hand: 4, daily_units: 2, days_left: 2 } });
  await p.run('itemSalesShow(1)');
  assert.match(p.app(), /ordered by hand/); assert.match(p.app(), /lead time isn.{1,5}t recorded/);
  assert.match(p.app(), /estimate couldn.{1,5}t be checked/); assert.match(p.app(), /Suggested order: not available/);
});
