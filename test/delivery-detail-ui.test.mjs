// Running low owner actions and the delivery detail screen (index.html) with a fake DOM and fetch. Synthetic data.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
function page(routes, { owner = false } = {}) {
  const elements = new Map(), calls = [];
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, className: '' }); return elements.get(id); };
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : owner && k === 'pd_owner' ? 'e'.repeat(48) : null), setItem() {} },
    window: { scrollTo() {} }, navigator: {},
    document: { getElementById: el, querySelector: () => null, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise,
    crypto: { randomUUID: () => 'op-' + Math.random().toString(36).slice(2) },
    fetch: async (url, opts = {}) => {
      const path = url.replace(/^.*delivery-app/, ''), body = opts.body ? JSON.parse(opts.body) : null;
      calls.push({ path, method: opts.method || 'GET', body });
      const [status, json] = await routes(path, body, calls.length);
      return { ok: status >= 200 && status < 300, status, json: async () => json };
    },
  });
  const run = s => vm.runInContext(s, ctx);
  // Keep archived ordering scenarios covered in this isolated fixture only.
  run(script.replace('const ORDER_GUIDE_ENABLED = false;', 'const ORDER_GUIDE_ENABLED = true;'));
  return { run, el, calls, app: () => el('app').innerHTML, posts: () => calls.filter(c => c.method === 'POST') };
}
const flush = () => new Promise(r => setImmediate(r));
const REQS = [
  { id: 1, stock_item_id: 17, name: 'Oat milk', supplier: 'Supplier A', requested_by: 'Fern', requested_at: '2026-11-30T09:00:00Z', status: 'open' },
  { id: 2, stock_item_id: null, name: 'Paper bags', supplier: null, requested_by: 'Rach', requested_at: '2026-11-30T09:05:00Z', status: 'open' },
];
const HOME = { owner: true, items: [], cards: [], recent: [], months: [], staff: [] };
const lowRoutes = (status) => async (p, b) => p === '/order-requests' ? [200, { owner: !!status.owner, staff: ['Fern'], requests: structuredClone(REQS) }]
  : b ? status.reply(p, b) : [200, HOME];

test('Running low: Got it / Cancel only on the owner device', async () => {
  const staff = page(lowRoutes({ owner: false }));
  await staff.run('lowScreen()');
  assert.doesNotMatch(staff.el('lowlist').innerHTML, /Got it|Cancel/);
  const josh = page(lowRoutes({ owner: true }), { owner: true });
  await josh.run('lowScreen()');
  assert.match(josh.el('lowlist').innerHTML, /lowStatus\(1,'received'\)/);
  assert.match(josh.el('lowlist').innerHTML, /lowStatus\(2,'cancelled'\)/);
});

test('Got it on a linked request -> received; Cancel on a free-text request -> cancelled; both leave the list', async () => {
  const a = page(lowRoutes({ owner: true, reply: (p, b) => [200, { ok: true, request: { id: Number(p.split('/')[3]), status: b.status } }] }), { owner: true });
  await a.run('lowScreen()');
  await a.run('lowStatus(1, "received")');
  await a.run('lowStatus(2, "cancelled")');
  const posts = a.posts();
  assert.deepEqual(posts.map(p => [p.path, p.body.status]), [['/owner/order-requests/1/status', 'received'], ['/owner/order-requests/2/status', 'cancelled']]);
  assert.ok(posts.every(p => p.body.op_id));
  assert.doesNotMatch(a.el('lowlist').innerHTML, /Oat milk|Paper bags/);
  assert.match(a.el('lowlist').innerHTML, /Nothing on the list/);
});

test('all four: Got it and Cancel each work on a linked and a free-text request', async () => {
  for (const [id, status] of [[1, 'cancelled'], [2, 'received']]) {
    const a = page(lowRoutes({ owner: true, reply: (p, b) => [200, { ok: true, request: { id: Number(p.split('/')[3]), status: b.status } }] }), { owner: true });
    await a.run('lowScreen()');
    await a.run(`lowStatus(${id}, "${status}")`);
    assert.deepEqual([a.posts()[0].path, a.posts()[0].body.status], [`/owner/order-requests/${id}/status`, status]);
    assert.doesNotMatch(a.el('lowlist').innerHTML, id === 1 ? /Oat milk/ : /Paper bags/);
  }
});

test('an uncertain reply keeps the op_id for the retry; op_conflict is an error, the item stays and the next try is a new op', async () => {
  let n = 0;
  const a = page(lowRoutes({ owner: true, reply: () => (++n === 1 ? [503, { ok: false, code: 'uncertain', error: 'Not sure' }]
    : n === 2 ? [409, { ok: false, code: 'op_conflict', error: 'This change was already sent for a different request.' }]
    : [200, { ok: true, request: { id: 2, status: 'cancelled' } }]) }), { owner: true });
  await a.run('lowScreen()');
  await a.run('lowStatus(2, "cancelled")');
  await a.run('lowStatus(2, "cancelled")');
  assert.match(a.el('lw2').innerHTML, /already sent for a different request/);
  assert.match(a.el('lowlist').innerHTML, /Paper bags/, 'refused: still listed');
  await a.run('lowStatus(2, "cancelled")');
  const ops = a.posts().map(p => p.body.op_id);
  assert.equal(ops[0], ops[1], 'retry after uncertain re-sends the same op');
  assert.notEqual(ops[2], ops[1], 'after op_conflict a new op is used');
  assert.doesNotMatch(a.el('lowlist').innerHTML, /Paper bags/);
});

test('a reply that does not name this request with a closed status is not trusted', async () => {
  for (const reply of [[200, { ok: true, request: { id: 99, status: 'cancelled' } }], [200, { ok: true, request: { id: 2, status: 'open' } }],
                       [409, { ok: false, code: 'already_closed' }]]) {
    const a = page(lowRoutes({ owner: true, reply: () => reply }), { owner: true });
    await a.run('lowScreen()');
    await a.run('lowStatus(2, "cancelled")');
    assert.match(a.el('lowlist').innerHTML, /Paper bags/, JSON.stringify(reply));
  }
  const ok = page(lowRoutes({ owner: true, reply: () => [409, { ok: false, code: 'already_closed', request: { id: 2, status: 'received' } }] }), { owner: true });
  await ok.run('lowScreen()');
  await ok.run('lowStatus(2, "cancelled")');
  assert.doesNotMatch(ok.el('lowlist').innerHTML, /Paper bags/, 'already received: off the list');
});

test('a late reply after leaving the list updates the data but never redraws the new screen', async () => {
  const pending = [];
  const a = page(async (p, b) => p === '/order-requests' ? [200, { owner: true, staff: ['Fern'], requests: structuredClone(REQS) }]
    : b ? new Promise(res => pending.push(res)) : [200, HOME], { owner: true });
  await a.run('lowScreen()');
  const saving = a.run('lowStatus(2, "cancelled")');
  await flush();
  await a.run('homeScreen()');
  await flush();
  const before = a.app(), list = a.el('lowlist').innerHTML;
  pending[0]([200, { ok: true, request: { id: 2, status: 'cancelled' } }]);
  await saving;
  assert.equal(a.app(), before);
  assert.equal(a.el('lowlist').innerHTML, list, 'the old list element is not redrawn');
  assert.equal(a.run('LOW.requests.some(x => x.id === 2)'), false);
});

// ---------- delivery detail
const INV = (owner) => ({ source_id: 'inv:1', supplier: 'Supplier A', invoice_number: '100', invoice_date: '2026-11-30', open_jobs: 1, owner,
  lines: [{ line_no: 1, description: 'Honey 500g', qty: 6, unit: 'each', department: 'Grocer', status: 'booked', stock_name: 'Honey jar',
            ...(owner ? { unit_price_ex_gst: 5, line_total_ex_gst: 30 } : {}) },
          { line_no: 2, description: 'Oats', qty: 2.5, unit: 'kg', department: 'Grocer', status: 'waiting', stock_name: null, ...(owner ? { line_total_ex_gst: 8 } : {}) }],
  ...(owner ? { total_ex: 38 } : {}) });

test('invoice rows open their lines; the Review button does not also open the row', async () => {
  const a = page(async () => [200, HOME]);
  const row = a.run('rdRow({kind:"invoice",id:"inv:1",supplier:"Supplier A",depts:["Grocer"],date:"2026-11-30",lines:2,booked:1,waiting:1})');
  assert.match(row, /onclick="invoiceScreen\(&quot;inv:1&quot;\)"/);
  a.run('RETAIL = {cards:[{source_id:"inv:1",open:1,lines:[]}],staff:[]}');
  const withReview = a.run('rdRow({kind:"invoice",id:"inv:1",supplier:"Supplier A",depts:["Grocer"],date:"2026-11-30",lines:2,booked:1,waiting:1})');
  assert.match(withReview, /event\.stopPropagation\(\);retailScreen/);
});

test('staff see products, quantities and status, with no cost column', async () => {
  const a = page(async (p) => p.startsWith('/recent-deliveries/') ? [200, INV(false)] : [200, HOME]);
  await a.run('invoiceScreen("inv:1")');
  assert.ok(a.calls.some(c => c.path === '/recent-deliveries/inv%3A1'));
  const h = a.app();
  assert.match(h, /Supplier A · #100/);
  assert.match(h, /Honey 500g/); assert.match(h, /6 each/); assert.match(h, /Booked to stock/); assert.match(h, /as Honey jar/);
  assert.match(h, /2\.5 kg/); assert.match(h, /Waiting to be matched/);
  assert.doesNotMatch(h, /Cost ex GST|\$30|\$38|total/i);
});

test('owner sees line costs and the retail total', async () => {
  const a = page(async (p) => p.startsWith('/recent-deliveries/') ? [200, INV(true)] : [200, HOME], { owner: true });
  await a.run('invoiceScreen("inv:1")');
  const h = a.app();
  assert.match(h, /Cost ex GST/); assert.match(h, /\$30\.00/); assert.match(h, /Lines total/); assert.match(h, /\$38\.00/);
});

test('missing delivery, load error and a late load after leaving', async () => {
  let a = page(async (p) => p.startsWith('/recent-deliveries/') ? [404, { error: 'none' }] : [200, HOME]);
  await a.run('invoiceScreen("x")');
  assert.match(a.app(), /no lines to show/);
  a = page(async (p) => p.startsWith('/recent-deliveries/') ? [500, { error: 'x' }] : [200, HOME]);
  await a.run('invoiceScreen("x")');
  assert.match(a.app(), /load this delivery/);
  let release;
  a = page(async (p) => p.startsWith('/recent-deliveries/') ? new Promise(r => { release = r; }) : [200, HOME]);
  const loading = a.run('invoiceScreen("inv:1")');
  await flush();
  await a.run('pricesScreen()');
  await flush();
  const before = a.app();
  release([200, INV(false)]);
  await loading;
  assert.equal(a.app(), before);
});

// ---------- Codex review of db4accc: a confirmed close applies across both views, and stale reads can't resurrect it
const inMin = (m) => new Date(Date.now() + m * 60000).toISOString();
const BOARD = () => ({ date: '2026-12-08', unscheduled: [structuredClone(REQS[1])], suppliers: [
  { supplier: 'Supplier A', cutoff_at: inMin(120), sheet_built_at: inMin(-5), lines: [
    { source: 'suggested', stock_item_id: 5, name: 'Honey jar', needs_order: true, order_packs: 2, pack_label: '2 x 6', planning_basis: 'stock', requests: [] },
    { source: 'both', stock_item_id: 17, name: 'Oat milk', needs_order: false, planning_basis: 'purchase_history', requests: [structuredClone(REQS[0])] } ] } ] });
// routes with deferrable GETs and POSTs: hold(path) parks the next matching call until released
function racePage() {
  const held = [];
  const holdNext = new Set();
  const a = page(async (p, b) => {
    const key = b ? 'POST' : p.split('?')[0];
    const answer = () => p === '/order-requests' ? [200, { owner: true, staff: ['Fern'], requests: structuredClone(REQS) }]
      : p.startsWith('/owner/due-today') ? [200, BOARD()]
      : b ? [200, { ok: true, request: { id: Number(p.split('/')[3]), status: b.status } }] : [200, HOME];
    if (holdNext.has(key)) { holdNext.delete(key); return new Promise(res => held.push({ key, release: () => res(answer()) })); }
    return answer();
  }, { owner: true });
  return { ...a, hold: (k) => holdNext.add(k), release: (k) => { const i = held.findIndex(h => h.key === k); held.splice(i, 1)[0].release(); } };
}

test('Running low close while the board loads: the board drops it too, keeps its day and nudges', async () => {
  const a = racePage();
  await a.run('lowScreen()');
  a.hold('POST');
  const saving = a.run('lowStatus(2, "cancelled")');      // free-text request, also in the board's unscheduled list
  await flush();
  await a.run('dueScreen(1)');                             // Tomorrow board read before the cancel committed
  a.run('nudge(0, 0, 1)');                                 // Honey 2 -> 3
  assert.match(a.app(), /Paper bags/);
  a.release('POST');
  await saving;
  assert.equal(a.run('DUE.unscheduled.some(x => x.id === 2)'), false);
  assert.doesNotMatch(a.app(), /Paper bags/, 'board redrawn without it');
  assert.match(a.app(), /Orders due tomorrow/);
  assert.match(a.run('orderText(0)'), /- 3 x 2 x 6 Honey jar/, 'nudge kept');
});

test('board close while Running low loads: the list drops it too', async () => {
  const a = racePage();
  await a.run('dueScreen(0)');
  a.hold('POST');
  const saving = a.run('reqStatus(1, "received")');      // linked request merged on the board
  await flush();
  await a.run('lowScreen()');
  assert.match(a.el('lowlist').innerHTML, /Oat milk/);
  a.release('POST');
  await saving;
  assert.equal(a.run('LOW.requests.some(x => x.id === 1)'), false);
  assert.doesNotMatch(a.el('lowlist').innerHTML, /Oat milk/, 'list redrawn without it');
  assert.equal(a.run('SCREEN'), 'low');
});

test('a read issued before the close but answered after it cannot bring the item back (list and board)', async () => {
  let a = racePage();
  await a.run('lowScreen()');
  a.hold('/order-requests');
  const reload = a.run('lowScreen()');                    // GET issued, still open
  await flush();
  await a.run('lowStatus(2, "cancelled")');                // close confirmed meanwhile
  a.release('/order-requests');                            // stale GET still lists request 2
  await reload;
  assert.equal(a.run('LOW.requests.some(x => x.id === 2)'), false);
  assert.doesNotMatch(a.el('lowlist').innerHTML, /Paper bags/);

  a = racePage();
  await a.run('lowScreen()');
  await a.run('lowStatus(2, "cancelled")');
  await a.run('lowStatus(1, "received")');
  await a.run('dueScreen(0)');                             // a board read after the closes still returns both
  assert.equal(a.run('DUE.unscheduled.some(x => x.id === 2)'), false);
  assert.equal(a.run('DUE.suppliers[0].lines.find(l => l.stock_item_id === 17).source'), 'suggested', 'merged line keeps the suggestion');
  assert.doesNotMatch(a.run('orderText(0)'), /Paper bags|Oat milk \(qty to confirm\)/);
});
