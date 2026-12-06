// Frontend hardening (4 Dec 2026): set-up note and halves tick on new products (6 Dec 2026). Synthetic data; fake DOM and fetch (no network).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const flush = () => new Promise(r => setImmediate(r));

function page(routes, { owner = false, checked = null } = {}) {
  const elements = new Map(), calls = [], box = { checked };
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, disabled: false, dataset: {}, className: '' }); return elements.get(id); };
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : owner && k === 'pd_owner' ? 'e'.repeat(48) : null), setItem() {} },
    window: { scrollTo() {} }, navigator: {},
    document: { getElementById: el, querySelector: () => box.checked, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise,
    crypto: { randomUUID: () => 'op-' + Math.random().toString(36).slice(2) },
    fetch: async (url, opts = {}) => {
      const path = url.replace(/^https:\/\/[^/]+\/functions\/v1\/[^/]+/, ''), body = opts.body ? JSON.parse(opts.body) : null;
      calls.push({ url, path, method: opts.method || 'GET', body, inline: 'inline' in opts });
      const r = await routes(path, body, calls);
      if (r === 'offline') throw new TypeError('Failed to fetch');
      const [status, json] = r;
      return { ok: status >= 200 && status < 300, status, json: async () => json };
    },
  });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  return { run, el, calls, box, app: () => el('app').innerHTML, posts: () => calls.filter(c => c.method === 'POST') };
}

// ---------- count jobs
const KG = { id: 11, kind: 'count', status: 'open', info: { description: 'Beans Green Round', qty: 0.5, unit: 'Kg', unit_price: 9.5 },
  candidates: [{ stock_item_id: 1, name: 'Beans green', count_unit: 'kg', last_count: 1 }] };
const BUNCH = { id: 12, kind: 'count', status: 'open', info: { description: 'Kale Tuscan', qty: 5, unit: 'Bunch', unit_price: 2.8 },
  candidates: [{ stock_item_id: 2, name: 'Kale', count_unit: 'bunch', last_count: 1 }] };
const SUNDRY = { id: 13, kind: 'count', status: 'open', info: { description: 'Sundry Fruit Sundry', qty: 5, unit: 'bunch', unit_price: 4 }, candidates: [] };
const BOX = { id: 14, kind: 'count', status: 'open', info: { description: 'Leeks DEC', qty: 1, unit: 'DEC', unit_price: 60 },
  candidates: [{ stock_item_id: 4, name: 'Leeks', count_unit: 'each', last_count: 36 }] };
const card = (tasks) => ({ source_id: 'syn-1', supplier: 'Synthetic', invoice_number: 'T1', invoice_date: '2026-12-04', tasks, boxes: [] });
function countPage(tasks, onCount, extra = {}) {
  const state = { tasks: structuredClone(tasks) };
  const a = page(async (p, b, calls) => {
    if (p === '/deliveries') return [200, { owner: false, staff: ['Fern', 'Rach'], cards: [card(state.tasks)] }];
    const m = p.match(/^\/tasks\/(\d+)\/count$/);
    if (m) return onCount(Number(m[1]), b, state);
    return [200, { owner: false, items: [], cards: [], recent: [], months: [], staff: [] }];
  }, extra);
  return { ...a, state };
}
const radio = (value, unit, last) => ({ value: String(value), dataset: { unit, last: last == null ? '' : String(last) } });
async function openDelivery(a) { await a.run('fetchDeliveries()'); a.run("deliveryScreen('syn-1'); WHO='Fern'"); }
const done = (state, id, b, extra = {}) => { const t = state.tasks.find(x => x.id === id); Object.assign(t, { status: b.stock_item_id ? 'done' : 'escalated', done_by: b.by, answer: { count: b.count, note: b.note, ...extra } }); };


// 6 Dec 2026: set-up note and "Also sold as halves" on a count-job new product
test('new product: set-up note and halves tick are sent; a match never sends them', async () => {
  const a = countPage([BOX], (id, b, st) => { done(st, id, b, { setup: 'automatic', also_half: b.also_half === true, setup_note: b.setup_note }); return [200, { ok: true, setup: 'automatic' }]; }, { checked: radio('', '', null) });
  await openDelivery(a);
  a.el('n14').value = '1'; a.el('us14').value = 'each';
  a.el('cn14').value = '  red papaya  '; a.el('ch14').checked = true;
  a.run('saveCount(14)');
  await a.run('saveCount(14)');
  await flush();
  const p = a.posts();
  assert.equal(p.length, 1);
  assert.equal(p[0].body.setup_note, 'red papaya');
  assert.equal(p[0].body.also_half, true);
  assert.match(a.app(), /Also sold as halves\. Note: red papaya\./);

  const b = countPage([BOX], (id, body, st) => { done(st, id, body); return [200, { ok: true }]; }, { checked: radio(4, 'each', 36) });
  await openDelivery(b);
  b.el('n14').value = '36'; b.el('cn14').value = 'ignored'; b.el('ch14').checked = true;
  await b.run('saveCount(14)');
  await flush();
  const q = b.posts();
  assert.equal(q.length, 1);
  assert.equal(q[0].body.setup_note, undefined);
  assert.equal(q[0].body.also_half, undefined);
});

test('new product without note or tick sends neither field (older behaviour)', async () => {
  const a = countPage([BOX], (id, b, st) => { done(st, id, b); return [200, { ok: true }]; }, { checked: radio('', '', null) });
  await openDelivery(a);
  a.el('n14').value = '1'; a.el('us14').value = 'each';
  a.run('saveCount(14)');
  await a.run('saveCount(14)');
  await flush();
  const p = a.posts();
  assert.equal(p.length, 1);
  assert.ok(!('setup_note' in p[0].body) && !('also_half' in p[0].body));
});

test('changing the halves tick after the confirm asks to confirm again', async () => {
  const a = countPage([BOX], (id, b, st) => { done(st, id, b); return [200, { ok: true }]; }, { checked: radio('', '', null) });
  await openDelivery(a);
  a.el('n14').value = '1'; a.el('us14').value = 'each';
  a.run('saveCount(14)');                  // first tap: confirm prompt
  a.el('ch14').checked = true;             // changed answer
  a.run('saveCount(14)');
  assert.equal(a.posts().length, 0, 'a changed answer needs a fresh confirmation');
});

test('photo-delivery lines: the halves tick is drawn and kept on the line', () => {
  const a = page(async () => [200, {}]);
  a.run(`LINES = [{ description: 'Papaya Red', qty: 1, unit: 'each', unit_price: 4, source: 'invoice', note: '', barcode: '', also_half: true }]; drawLines();`);
  assert.match(a.el('ln').innerHTML, /checked onchange="LINES\[0\]\.also_half=this\.checked"> Also sold as halves/);
});
