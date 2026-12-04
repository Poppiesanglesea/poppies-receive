// 4 Dec 2026 tidy-up of Josh-only screens: Orders due today folds lines with no suggestion; Price decisions keeps new items in one tap. Synthetic fixtures.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const OPEN = { id: 4, stock_item_id: 2, name: 'Honey jar', supplier: 'Supplier A', requested_by: 'Rach', requested_at: '2026-12-06T23:14:00Z', status: 'open', qty_hint: '1 left' };

function page(routes, { owner = false } = {}) {
  const elements = new Map(), calls = [];
  const el = id => {
    if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, className: '', disabled: false });
    return elements.get(id);
  };
  let copied = null;
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : owner && k === 'pd_owner' ? 'e'.repeat(48) : null), setItem() {} },
    window: { scrollTo() {} }, navigator: { clipboard: { writeText: async t => { copied = t; } } },
    document: { getElementById: el, querySelector: () => null, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise, crypto: { randomUUID: () => 'op-' + (calls.length + Math.random()).toString(36) },
    fetch: async (url, opts = {}) => {
      const path = url.replace(/^.*delivery-app/, '');
      const body = opts.body ? JSON.parse(opts.body) : null;
      calls.push({ path, method: opts.method || 'GET', body, headers: opts.headers });
      const [status, json] = await routes(path, body, calls.length);
      return { ok: status >= 200 && status < 300, status, json: async () => json };
    },
  });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  return { run, el, calls, copied: () => copied, app: () => el('app').innerHTML };
}

const BOARD = { date: '2026-12-07', unscheduled: [], suppliers: [
  { supplier: 'PFD', cutoff_at: null, lines: [
    { source: 'suggested', stock_item_id: 1, name: 'Butter 5kg', needs_order: true, order_packs: 1, requests: [] },
    { source: 'suggested', stock_item_id: 2, name: 'Feta tub', needs_order: false, order_packs: null, hold_reason: 'Limited delivery history — choose quantity manually', requests: [] },
    { source: 'staff', stock_item_id: 3, name: 'Cream', needs_order: false, requests: [{ ...OPEN, id: 21, name: 'Cream' }] } ] },
  { supplier: 'Istra', cutoff_at: null, lines: [] } ] };

test('Orders due: lines with no suggestion fold into "check these"; staff requests and suggestions stay on top', async () => {
  const a = page(async () => [200, structuredClone(BOARD)], { owner: true });
  await a.run('dueScreen(0)');
  const h = a.app(), fold = h.indexOf('No suggestion — check these (1)');
  assert.ok(fold > 0, 'folded section shown');
  assert.ok(h.indexOf('Butter 5kg') < fold && h.indexOf('Cream') < fold, 'suggested and staff lines above the fold');
  assert.ok(h.indexOf('Feta tub') > fold, 'no-suggestion line inside the fold');
  assert.match(h, /Also ordering today, nothing suggested: Istra\./);
  // a quantity typed on a folded line still goes into the copied order
  a.run('nudge(0,1,1)');
  await a.run('copyOrder(0)');
  assert.match(a.copied(), /- 1 x Feta tub/);
  assert.match(a.copied(), /Butter 5kg/);
});

const NEWHOLD = (id, name, old, cost) => ({ id, kind: 'hold', status: 'open', info: { name, old, per: 'each', new: null, origin: 'new_item', cost_new: cost, note: 'New Alfresco item, in Square now…' } });
const CARDS = [{ source_id: 'inv-1', supplier: 'Alfresco', invoice_date: '2026-12-03', open: 3, tasks: [
  NEWHOLD(233, 'Tulip Stick', 6.5, 2.8), NEWHOLD(234, 'Wildflower Bouquet', 3.95, 1.75),
  { id: 244, kind: 'hold', status: 'open', info: { name: 'Chickens', old: 34.9, new: 48.5, pct: 39, per: 'each', origin: 'packaged', note: 'Cost is per bird.' } } ] }];

test('Price decisions: a new item reads as one plain line with its cost; Keep all keeps only the new items', async () => {
  let cards = structuredClone(CARDS);
  const a = page(async (p, body) => {
    if (p === '/deliveries') return [200, { owner: true, staff: [], cards }];
    const m = p.match(/^\/owner\/tasks\/(\d+)\/decide$/);
    if (m) { cards[0].tasks.find(t => t.id === Number(m[1])).status = 'kept'; return [200, { ok: true }]; }
    return [200, {}];
  }, { owner: true });
  await a.run('joshScreen()');
  let h = a.app();
  assert.match(h, /Tulip Stick<\/b> — new, in Square at \$6\.50 each\./);
  assert.match(h, /Cost \$2\.80 ex GST\./);
  assert.doesNotMatch(h, /No worked-out price/);
  assert.doesNotMatch(h, /New Alfresco item, in Square now/, 'the long note is not repeated');
  assert.match(h, /Cost is per bird\./, 'a packaged price change keeps its note');
  assert.match(h, /Keep all 2 new prices/);
  await a.run('keepAll("inv-1")');
  const posts = a.calls.filter(c => c.method === 'POST');
  assert.deepEqual(posts.map(c => c.path), ['/owner/tasks/233/decide', '/owner/tasks/234/decide']);
  assert.ok(posts.every(c => c.body.decision === 'keep' && c.body.price === null));
  h = a.app();
  assert.match(h, /Kept 2 prices as they are in Square\./);
  assert.match(h, /Chickens/);
  assert.doesNotMatch(h, /Keep all/);
});

test('Keep all stops at the first refusal and says how many were kept', async () => {
  const cards = structuredClone(CARDS);
  const a = page(async (p) => {
    if (p === '/deliveries') return [200, { owner: true, staff: [], cards }];
    if (p === '/owner/tasks/233/decide') { cards[0].tasks[0].status = 'kept'; return [200, { ok: true }]; }
    if (p === '/owner/tasks/234/decide') return [409, { error: 'Already decided.' }];
    return [200, {}];
  }, { owner: true });
  await a.run('joshScreen()');
  await a.run('keepAll("inv-1")');
  assert.match(a.app(), /Kept 1 of 2\. Already decided\. Try again for the rest\./);
});
