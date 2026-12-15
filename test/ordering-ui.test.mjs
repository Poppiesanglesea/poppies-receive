// Supplier ordering v1: page behaviour (index.html) with a fake DOM and fetch. Fixtures are synthetic.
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
  // Keep archived ordering scenarios covered in this isolated fixture only.
  run(script.replace('const ORDER_GUIDE_ENABLED = false;', 'const ORDER_GUIDE_ENABLED = true;'));
  return { run, el, calls, copied: () => copied, app: () => el('app').innerHTML };
}
const flush = () => new Promise(r => setImmediate(r));

test('Stock tab opens Running low; owner sees the ordering buttons on the Josh tab, staff do not', async () => {
  const routes = async (p) => p === '/recent' ? [200, { owner: true, items: [] }] : p === '/deliveries' ? [200, { owner: true, cards: [], staff: [] }] : [200, { cards: [], recent: [], months: [], staff: [], requests: [] }];
  const josh = page(routes, { owner: true });
  await josh.run('goTab("stock")'); await flush();
  assert.match(josh.app(), /<h2>Running low<\/h2>/);
  await josh.run('goTab("josh")'); await flush();
  assert.match(josh.el('own-needs').innerHTML, /orders due today/);
  // 4 Dec tidy-up: the supplier calendar moved inside Orders due today (its button is at the bottom of that board)
  assert.doesNotMatch(josh.el('own-needs').innerHTML, /supplier calendar/);
  assert.match(script, /onclick="calScreen\(\)">Supplier calendar<\/button><button class="secondary" onclick="homeScreen\(\)">Back/);
  const staff = page(async (p) => p === '/recent' ? [200, { owner: false, items: [] }] : [200, { owner: false, cards: [], recent: [], months: [], staff: [], requests: [] }]);
  await staff.run('goTab("stock")'); await flush();
  assert.match(staff.app(), /Running low/);
  await staff.run('goTab("josh")'); await flush();
  assert.doesNotMatch(staff.el('own-needs').innerHTML, /orders due/);
  assert.equal(staff.run('TAB'), 'today', 'a device without the owner key is sent back to Today');
});

test('Running low: search, tap the product, tap your name -> one POST with item, name and an op_id', async () => {
  const a = page(async (p, b) => {
    if (p === '/order-requests' && !b) return [200, { owner: false, staff: ['Fern', 'Rach'], requests: [OPEN] }];
    if (p.startsWith('/order-items/search')) return [200, [{ stock_item_id: 17, name: 'Oat milk', department: 'Cafe', supplier: 'Supplier A', open_request: null }]];
    return [200, { ok: true, request: { id: 9, name: 'Oat milk', supplier: 'Supplier A', requested_by: b.by, status: 'open' } }];
  });
  await a.run('lowScreen()');
  assert.match(a.el('lowlist').innerHTML, /Supplier A/);
  assert.match(a.el('lowlist').innerHTML, /Honey jar/);
  a.el('lowq').value = 'oat';
  await a.run('lowSearch()');
  assert.match(a.el('lowres').innerHTML, /Oat milk/);
  assert.match(a.el('lowres').innerHTML, /Not listed\?/);
  a.run('lowPick(0)');
  assert.match(a.app(), /Tap your name/);
  a.el('low-qty').value = '2 left';
  await a.run('lowSave(1)');
  const post = a.calls.filter(c => c.method === 'POST');
  assert.equal(post.length, 1);
  assert.equal(post[0].path, '/order-requests');
  assert.equal(post[0].body.stock_item_id, 17);
  assert.equal(post[0].body.by, 'Rach');
  assert.equal(post[0].body.qty_hint, '2 left');
  assert.ok(post[0].body.op_id);
  assert.match(a.app(), /Added to the list/);
});

test('Running low: an item already on the list says so without saving again', async () => {
  const a = page(async (p) => p.startsWith('/order-items/search') ? [200, [{ stock_item_id: 2, name: 'Honey jar', open_request: OPEN }]]
    : [200, { staff: ['Fern'], requests: [] }]);
  await a.run('lowScreen()');
  a.el('lowq').value = 'honey';
  await a.run('lowSearch()');
  assert.match(a.el('lowres').innerHTML, /Already on the list/);
  a.run('lowPick(0)');
  assert.match(a.app(), /Already on the list/);
  assert.match(a.app(), /Rach/);
  assert.equal(a.calls.filter(c => c.method === 'POST').length, 0);
});

test('Running low: "not listed" free text; a lost reply re-sends the same op_id, a changed note gets a new one', async () => {
  let n = 0;
  const a = page(async (p, b) => {
    if (!b) return [200, { staff: ['Fern'], requests: [] }];
    n++;
    if (n === 1) return [503, { ok: false, code: 'uncertain', error: "The app couldn't confirm whether this was saved. Tap again — it won't be saved twice." }];
    if (n === 2) return [400, { ok: false, code: 'invalid', error: 'Too much text.' }];
    return [200, { ok: true, request: { id: 3, name: 'Paper bags' } }];
  });
  await a.run('lowScreen()');
  a.el('lowq').value = 'Paper bags';
  a.run('lowPick(-1)');
  a.run('lowDept("Grocer")');
  await a.run('lowSave(0)');
  assert.match(a.el('low-msg').innerHTML, /Tap <b>Fern<\/b> again — it won't be added twice/);
  await a.run('lowSave(0)');
  a.el('low-note').value = 'shorter';
  await a.run('lowSave(0)');
  const posts = a.calls.filter(c => c.method === 'POST').map(c => c.body);
  assert.equal(posts[0].free_text, 'Paper bags');
  assert.equal(posts[0].department, 'Grocer');
  assert.equal(posts[0].op_id, posts[1].op_id);
  assert.notEqual(posts[2].op_id, posts[1].op_id);
  assert.match(a.app(), /Added to the list/);
});

const inMin = m => new Date(Date.now() + m * 60000).toISOString();
const DUE = {
  date: '2026-12-07',
  suppliers: [
    { supplier: 'Closed Co', cutoff_at: inMin(-30), cutoff_local: '09:00:00', order_channel: 'email', order_target: 'orders inbox', min_order_value: null, lines: [], schedule_confirmed_on: '2026-11-30' },
    { supplier: 'Supplier A', cutoff_at: inMin(130.5), cutoff_local: '13:00:00', order_channel: 'ordermentum', order_target: null, min_order_value: 100, min_order_confirmed: false,
      basket_estimate: 20, basket_lines: 1, standing_order: false, schedule_confirmed_on: null,
      lines: [
        { source: 'suggested', stock_item_id: 2, name: 'Honey jar', needs_order: true, order_packs: 2, pack_label: '2 x 6', planning_basis: 'stock', requests: [] },
        { source: 'both', stock_item_id: 4, name: 'Granola', needs_order: false, order_packs: null, planning_basis: 'purchase_history', check_count: true,
          hold_reason: 'Limited delivery history — choose quantity manually', requests: [{ ...OPEN, id: 11, name: 'Granola' }] },
        { source: 'suggested', stock_item_id: 5, name: 'Shelf thing', needs_order: false, planning_basis: 'manual_retail_sales', hold_reason: 'Manual order — check shelves', requests: [] },
        { source: 'staff', stock_item_id: null, name: 'Paper bags', requests: [{ ...OPEN, id: 12, name: 'Paper bags', requested_by: 'Fern' }] } ] },
    { supplier: 'No Cutoff Co', cutoff_at: null, lines: [] } ],
  unscheduled: [{ ...OPEN, id: 13, name: 'Candle', supplier: 'Supplier C' }],
};

test('Due today: cards open-first by cut-off, countdown, method, minimum, hold reasons and who asked', async () => {
  const a = page(async () => [200, structuredClone(DUE)], { owner: true });
  await a.run('dueScreen(0)');
  const h = a.app();
  assert.ok(h.indexOf('Supplier A') < h.indexOf('No Cutoff Co') && h.indexOf('No Cutoff Co') < h.indexOf('Closed Co'), 'open, then no cut-off, then closed');
  assert.match(h, /closes in 2h 10m/);
  // 4 Dec tidy-up: suppliers with no lines are one line under the cards (same order), not empty cards
  assert.match(h, /Also ordering today, nothing suggested: No Cutoff Co, Closed Co\./);
  assert.doesNotMatch(h, /<h3 style="margin:0">No Cutoff Co<\/h3>/);
  assert.match(h, /Ordermentum/);
  assert.match(h, /Minimum \$100\.00 \(unconfirmed\)/);
  assert.match(h, /basket about \$20\.00 from 1 line/);
  assert.match(h, /Limited delivery history — choose quantity manually/, 'purchase-history hold reason shown');
  assert.match(h, /schedule not confirmed/);
  assert.match(h, /Check shelves — manual lines \(1\)/);
  assert.match(h, /Paper bags/);
  assert.match(h, /Fern/);
  assert.match(h, /suppliers not ordering today/);
  assert.match(h, /Candle/);
  assert.match(h, /Suggestions only/);
  assert.ok(a.calls.some(c => c.path.startsWith('/owner/due-today?date=')));
});

test('Due today: Tomorrow asks for the next Melbourne date', async () => {
  const a = page(async () => [200, structuredClone(DUE)], { owner: true });
  await a.run('dueScreen(1)');
  const d0 = a.run('melDate(0)'), d1 = a.run('melDate(1)');
  assert.ok(a.calls.some(c => c.path === '/owner/due-today?date=' + d1));
  assert.equal(new Date(d1 + 'T00:00:00Z') - new Date(d0 + 'T00:00:00Z'), 86400000);
  assert.match(a.app(), /Orders due tomorrow/);
});

test('Due today: quantity nudges stay client-side and go into the copied order', async () => {
  const a = page(async () => [200, structuredClone(DUE)], { owner: true });
  await a.run('dueScreen(0)');
  const i = a.run('DUE.suppliers.findIndex(s => s.supplier === "Supplier A")');
  a.run(`nudge(${i},0,1)`);          // honey 2 -> 3
  a.run(`nudge(${i},1,1)`);          // granola 0 -> 1
  await a.run(`copyOrder(${i})`);
  const text = a.copied();
  assert.match(text, /^Order for Supplier A/);
  assert.match(text, /- 3 x 2 x 6 Honey jar/);
  assert.match(text, /- 1 x Granola/);
  assert.match(text, /- Paper bags \(qty to confirm\)/);
  assert.doesNotMatch(text, /Shelf thing/);
  assert.equal(a.calls.filter(c => c.method === 'POST').length, 0, 'nothing is saved or sent');
});

test('Due today: mark a request on order / cancelled; a retry after an uncertain reply re-uses the op_id', async () => {
  let n = 0;
  const a = page(async (p, b) => {
    if (!b) return [200, structuredClone(DUE)];
    n++;
    return n === 1 ? [503, { ok: false, code: 'uncertain', error: 'Not sure' }] : [200, { ok: true, request: { id: 11, status: b.status } }];
  }, { owner: true });
  await a.run('dueScreen(0)');
  await a.run('reqStatus(11, "on_order")');
  assert.match(a.el('rq11').innerHTML, /Try again/);
  await a.run('reqStatus(11, "on_order")');
  const posts = a.calls.filter(c => c.method === 'POST');
  assert.equal(posts[0].path, '/owner/order-requests/11/status');
  assert.equal(posts[0].body.op_id, posts[1].body.op_id);
  assert.match(a.el('rq11').innerHTML, /on order/);
  await a.run('reqStatus(12, "cancelled")');
  assert.equal(a.calls.filter(c => c.method === 'POST').at(-1).body.status, 'cancelled');
  assert.notEqual(a.calls.filter(c => c.method === 'POST').at(-1).body.op_id, posts[0].body.op_id);
});

test('Supplier calendar: missing fields highlighted; save sends the calendar fields only', async () => {
  const rows = [
    { supplier: 'Supplier A', orphan: false, order_days: ['Mon'], cutoff_local: '13:00', order_channel: 'ordermentum', missing: ['delivery_days', 'departments', 'schedule_confirmed_on'] },
    { supplier: 'Supplier B', orphan: false, missing: ['order_days', 'cutoff_local', 'order_channel', 'delivery_days', 'departments', 'schedule_confirmed_on'] },
    { supplier: 'Done Co', orphan: false, order_days: ['Tue'], missing: [] } ];
  const a = page(async (p, b) => !b ? [200, structuredClone(rows)] : [200, { ok: true, schedule: { ...rows[1], supplier: 'Supplier B', order_days: b.order_days, missing: [] } }], { owner: true });
  await a.run('calScreen()');
  assert.match(a.app(), /1 of 3 regular suppliers complete/);
  assert.equal((a.app().match(/class="miss"/g) || []).length, 7, 'Supplier A: delivers + confirmed; Supplier B: all five shown columns');
  a.run('CAL.missingOnly = true; drawCal()');
  assert.doesNotMatch(a.app(), /Done Co/);
  a.run('calEdit(1)');
  a.run('calToggle("order_days","Wed"); calToggle("order_days","Mon"); calToggle("departments","Grocer")');
  a.el('cal-cut').value = '16:00'; a.el('cal-ch').value = 'email'; a.el('cal-tgt').value = 'orders inbox'; a.el('cal-so').value = 'no';
  a.el('cal-son').value = ''; a.el('cal-conf').checked = false;
  await a.run('calSave()');
  const post = a.calls.find(c => c.method === 'POST');
  assert.equal(post.path, '/owner/supplier-schedules');
  assert.deepEqual(post.body, { supplier: 'Supplier B', order_days: ['Mon', 'Wed'], delivery_days: null, departments: ['Grocer'], cutoff_local: '16:00',
    order_channel: 'email', order_target: 'orders inbox', standing_order: false, standing_order_note: null, schedule_confirmed_on: null });
  assert.match(a.app(), /Saved Supplier B/);
});

// ---------- review 30 Nov (Codex): regressions
const DUE2 = () => {
  const d = structuredClone(DUE);
  const a = d.suppliers.find(s => s.supplier === 'Supplier A');
  a.lines[0] = { ...a.lines[0], source: 'both', requests: [{ ...OPEN, id: 14, name: 'Honey jar' }] };   // valid suggestion + staff request
  return d;
};
const boardPage = (reply) => page(async (p, b) => !b ? [200, DUE2()] : reply(b, p), { owner: true });
const idxA = (a) => a.run('DUE.suppliers.findIndex(s => s.supplier === "Supplier A")');

test('copy: a staff request merged with a held suggestion is kept with "qty to confirm" without any nudge', async () => {
  const a = boardPage(() => [200, { ok: true }]);
  await a.run('dueScreen(0)');
  const i = idxA(a);
  await a.run(`copyOrder(${i})`);
  assert.match(a.copied(), /- Granola \(qty to confirm\)/);
  assert.match(a.copied(), /- Paper bags \(qty to confirm\)/);
  assert.match(a.copied(), /- 2 x 2 x 6 Honey jar/);
  a.run(`setQty(${i},1,0)`);                      // Josh chose 0 on purpose: left out
  await a.run(`copyOrder(${i})`);
  assert.doesNotMatch(a.copied(), /Granola/);
});

test('cancel: a staff-only line leaves the board and the copied order; a suggestion keeps its own quantity', async () => {
  const a = boardPage((b, p) => [200, { ok: true, request: { id: Number(p.split('/')[3]), status: b.status } }]);
  await a.run('dueScreen(0)');
  let i = idxA(a);
  a.run(`nudge(${i},0,1)`);                       // honey 2 -> 3
  await a.run('reqStatus(12, "cancelled")');      // staff-only Paper bags
  i = idxA(a);
  await a.run(`copyOrder(${i})`);
  assert.doesNotMatch(a.copied(), /Paper bags/);
  assert.doesNotMatch(a.app(), /Paper bags/);
  assert.match(a.app(), /taken off the list/);
  await a.run('reqStatus(14, "cancelled")');      // the request on the honey suggestion
  i = idxA(a);
  await a.run(`copyOrder(${i})`);
  assert.match(a.copied(), /- 3 x 2 x 6 Honey jar/, 'suggestion and its nudged quantity stay');
  assert.equal(a.run(`DUE.suppliers[${i}].lines[0].source`), 'suggested');
});

test('an already_closed (received) reply also takes the request off the board and the unscheduled list', async () => {
  const a = boardPage((b, p) => [409, { ok: false, code: 'already_closed', request: { id: Number(p.split('/')[3]), status: 'received' } }]);
  await a.run('dueScreen(0)');
  await a.run('reqStatus(13, "on_order")');       // unscheduled Candle, received meanwhile
  assert.doesNotMatch(a.app(), /Candle/);
  assert.match(a.app(), /already received/);
  await a.run('reqStatus(11, "on_order")');       // Granola request, received meanwhile
  const i = idxA(a);
  await a.run(`copyOrder(${i})`);
  assert.doesNotMatch(a.copied(), /Granola/);
  assert.match(a.app(), /Granola/, 'the held suggestion itself stays on the board');
});

test('stock suggestion age: full date when fresh, a visible warning when the refresh has stopped', async () => {
  const mk = (minsAgo) => page(async () => {
    const d = structuredClone(DUE);
    for (const s of d.suppliers) s.sheet_built_at = new Date(Date.now() - minsAgo * 60000).toISOString();
    return [200, d];
  }, { owner: true });
  const fresh = mk(12);
  await fresh.run('dueScreen(0)');
  assert.match(fresh.app(), /Stock suggestions as at .+ \(12 min ago\)/);
  assert.doesNotMatch(fresh.app(), /out of date/);
  const old = mk(7 * 1440);
  await old.run('dueScreen(0)');
  assert.match(old.app(), /out of date/);
  assert.match(old.app(), /7 days ago/);
});

// ---------- Codex hardening pass (30 Nov)
test('countdowns keep running after a request closes and the board redraws', async () => {
  const a = boardPage((b, p) => [200, { ok: true, request: { id: Number(p.split('/')[3]), status: b.status } }]);
  a.run('globalThis.__tick = null; setInterval = (f) => { globalThis.__tick = f; return 1; }; clearInterval = () => { globalThis.__cleared = (globalThis.__cleared || 0) + 1; };');
  await a.run('dueScreen(0)');
  await a.run('reqStatus(12, "cancelled")');      // redraws the board
  const i = a.run('DUE.suppliers.findIndex(s => s.supplier === "Supplier A")');
  a.el('cd' + i).textContent = 'stale';
  a.run('__cleared = 0; __tick()');
  assert.match(a.el('cd' + i).textContent, /closes in/, 'the timer bound to the redrawn board still ticks');
  assert.equal(a.run('__cleared'), 0);
});

test('suppliers due but no stock snapshot yet: a visible warning, not an empty-looking board', async () => {
  const a = page(async () => [200, structuredClone(DUE)], { owner: true });   // fixture has no sheet_built_at
  await a.run('dueScreen(0)');
  assert.match(a.app(), /Stock suggestions aren't available yet/);
  const none = page(async () => [200, { date: '2026-12-07', suppliers: [], unscheduled: [] }], { owner: true });
  await none.run('dueScreen(0)');
  assert.doesNotMatch(none.app(), /aren't available yet/);
});

// ---------- Codex hardening pass 2 (30 Nov)
test('a refused change (409 op_conflict) is an error: the item stays and nothing is reported as saved', async () => {
  const a = boardPage(() => [409, { ok: false, code: 'op_conflict', error: 'This change was already sent for a different request.' }]);
  await a.run('dueScreen(0)');
  await a.run('reqStatus(12, "cancelled")');
  assert.match(a.el('rq12').innerHTML, /already sent for a different request/);
  assert.match(a.app(), /Paper bags/);
  assert.doesNotMatch(a.app(), /taken off the list/);
  const i = idxA(a);
  await a.run(`copyOrder(${i})`);
  assert.match(a.copied(), /Paper bags/);
  // a 200 that does not name this request with a real status is not trusted either
  const b = boardPage(() => [200, { ok: true, request: { id: 999, status: 'cancelled' } }]);
  await b.run('dueScreen(0)');
  await b.run('reqStatus(12, "cancelled")');
  assert.match(b.app(), /Paper bags/);
});

// a page whose writes wait until the test releases them
function deferredPage(reads) {
  const pending = [];
  const a = page(async (p, b) => b ? new Promise(res => pending.push({ p, b, res })) : reads(p), { owner: true });
  return { ...a, pending };
}
const CAL_ROWS = [{ supplier: 'Supplier B', orphan: false, missing: ['order_days'] }];
const reads = (p) => p.startsWith('/owner/supplier-schedules') ? [200, structuredClone(CAL_ROWS)]
  : p.startsWith('/owner/due-today') ? [200, DUE2()]
  : [200, { owner: true, items: [], cards: [], recent: [], months: [], staff: [] }];   // home screen reads

test('a late status reply never redraws a screen the user has left, but still updates the board data', async () => {
  const a = deferredPage(reads);
  await a.run('dueScreen(0)');
  const saving = a.run('reqStatus(12, "cancelled")');
  await flush();
  await a.run('calScreen()'); a.run('calEdit(0)');
  a.el('cal-tgt').value = 'typed but not saved';
  const before = a.app();
  a.pending[0].res([200, { ok: true, request: { id: 12, status: 'cancelled' } }]);
  await saving;
  assert.equal(a.app(), before, 'the calendar editor is still showing');
  assert.equal(a.run('SCREEN'), 'cal-edit');
  assert.equal(a.run('DUE.suppliers.find(s => s.supplier === "Supplier A").lines.some(l => l.name === "Paper bags")'), false, 'board data reconciled');
});

test('Today/Tomorrow while a cancel is pending: the confirmed close also applies to the newly loaded board', async () => {
  const a = deferredPage(reads);
  await a.run('dueScreen(0)');
  const saving = a.run('reqStatus(12, "cancelled")');
  await flush();
  await a.run('dueScreen(1)');                     // Tomorrow's board was read while request 12 was still open
  const i = idxA(a);
  a.run(`nudge(${i},0,1)`);                         // an unrelated edit on the new board
  a.pending[0].res([200, { ok: true, request: { id: 12, status: 'cancelled' } }]);
  await saving;
  assert.match(a.app(), /Orders due tomorrow/, 'still on Tomorrow');
  assert.doesNotMatch(a.app(), /Paper bags/);
  await a.run(`copyOrder(${idxA(a)})`);
  assert.doesNotMatch(a.copied(), /Paper bags/, 'a confirmed-closed request is never copyable');
  assert.match(a.copied(), /- 3 x 2 x 6 Honey jar/, 'the unrelated nudge is kept');
});

test('calendar: Back (or Home) while a save is pending — the late reply updates the list but never redraws', async () => {
  for (const leave of ['drawCal()', 'homeScreen()']) {
    const a = deferredPage(reads);
    await a.run('calScreen()'); a.run('calEdit(0)');
    a.run('calToggle("order_days","Mon")');
    for (const id of ['cal-cut', 'cal-ch', 'cal-tgt', 'cal-so', 'cal-son']) a.el(id).value = '';
    const saving = a.run('calSave()');
    await flush();
    await a.run(leave);
    await flush();
    const before = a.app();
    a.pending[0].res([200, { ok: true, schedule: { ...CAL_ROWS[0], order_days: ['Mon'], missing: [] } }]);
    await saving;
    assert.equal(a.app(), before, leave);
    assert.doesNotMatch(a.app(), /Saved Supplier B/);
    assert.deepEqual(a.run('JSON.parse(JSON.stringify(CAL.rows[0].order_days))'), ['Mon'], 'list data updated');
  }
});

// ---------- 2 Dec: a supplier with two schedules (e.g. produce and dairy runs)
test('two schedules for one supplier: two labelled cards and calendar rows; a save targets that schedule', async () => {
  const card = (key, label, cut, item) => ({ supplier: 'Two Run Co', schedule_key: key, schedule_label: label, cutoff_local: cut, cutoff_at: null,
    order_channel: 'excel_form', lines: [{ source: 'suggested', stock_item_id: item.id, name: item.name, needs_order: true, order_packs: 2, pack_label: 'box', requests: [] }] });
  const due = { date: '2026-12-09', sheet_built_at: new Date().toISOString(), unscheduled: [],
    suppliers: [card('two a', 'Two Run Co (dairy)', '14:00', { id: 1, name: 'Milk' }), card('two b', 'Two Run Co (produce)', '18:00', { id: 2, name: 'Apples' })] };
  const rows = [
    { supplier: 'Two Run Co', schedule_key: 'two a', schedule_label: 'Two Run Co (dairy)', save_as: 'Two Run Co (dairy)', orphan: false, order_days: ['Wed'], missing: [] },
    { supplier: 'Two Run Co', schedule_key: 'two b', schedule_label: 'Two Run Co (produce)', save_as: 'Two Run Co (produce)', orphan: false, order_days: ['Wed'], missing: [] },
    { supplier: 'Solo Co', schedule_key: 'solo', schedule_label: null, save_as: 'Solo Co', orphan: false, order_days: ['Mon'], missing: [] } ];
  const a = page(async (p, b) => p.startsWith('/owner/due-today') ? [200, structuredClone(due)]
    : !b ? [200, structuredClone(rows)] : [200, { ok: true, schedule: { ...rows[1], order_target: b.order_target } }], { owner: true });
  await a.run('dueScreen(0)'); await flush();
  assert.match(a.app(), /Two Run Co \(dairy\)/);
  assert.match(a.app(), /Two Run Co \(produce\)/);
  a.run('nudge(0,0,1)');
  assert.equal(a.run('lineQty(DUE.suppliers[1], DUE.suppliers[1].lines[0], 0)'), 2, 'quantities are kept per schedule');
  await a.run('copyOrder(1)'); await flush();
  assert.match(a.copied() || a.el('cp1').innerHTML, /Order for Two Run Co \(produce\)/);
  await a.run('calScreen()');
  assert.match(a.app(), /Two Run Co \(dairy\)[\s\S]*Two Run Co \(produce\)[\s\S]*Solo Co/);
  a.run('calEdit(1)');
  a.el('cal-tgt').value = 'produce form';
  await a.run('calSave()');
  const post = a.calls.find(c => c.method === 'POST');
  assert.equal(post.body.supplier, 'Two Run Co (produce)');
  assert.match(a.app(), /Saved Two Run Co \(produce\)/);
});

test('check_shelves schedule: suggested lines fold under Check shelves; staff requests stay on the card', async () => {
  const due = { date: '2026-12-09', sheet_built_at: new Date().toISOString(), unscheduled: [], suppliers: [{
    supplier: 'Shelf Co', schedule_key: 'shelf', check_shelves: true, cutoff_local: null, cutoff_at: null, order_channel: 'email', lines: [
      { source: 'suggested', stock_item_id: 1, name: 'Kale', needs_order: true, order_packs: 3, pack_label: 'bunch', planning_basis: 'purchase', requests: [] },
      { source: 'staff', stock_item_id: 2, name: 'Lemons', needs_order: null, requests: [{ ...OPEN, id: 21, name: 'Lemons', supplier: 'Shelf Co' }] } ] }] };
  const a = page(async () => [200, structuredClone(due)], { owner: true });
  await a.run('dueScreen(0)'); await flush();
  const html = a.app(), fold = html.indexOf('Check shelves');
  assert.ok(fold > 0, 'fold shown');
  assert.match(html, /Check shelves — manual lines \(1\)/);
  assert.ok(html.indexOf('Lemons') < fold && html.indexOf('Kale') > fold, 'request on the card, suggestion folded');
  assert.doesNotMatch(html, /No suggestions or staff requests/);
});

test('produce evidence is in count units, kept manual, and costed only after an edit',async()=>{
 const fixture=structuredClone(DUE), s=fixture.suppliers[1];
 s.lines=[{name:'Beans',stock_item_id:50,count_unit:'kg',pack_label:'5 kg',needs_order:true,order_packs:5,planning_basis:'manual_retail_sales',
   guide:{cost:21.45,sold7:3.5,sold28:18,through:'2026-12-11'},requests:[]}];
 s.min_order_confirmed=true;
 const a=page(async()=>[200,fixture],{owner:true});
 await a.run('dueScreen(0)');
 assert.match(a.app(),/Sold 3.5 kg in 7 days · 18 in 28 days/);
 assert.match(a.app(),/4-week average 4.5 kg/);
 assert.doesNotMatch(a.run('orderText(1)'),/Beans/);
 a.run('setQty(1,0,2)');
 assert.match(a.el('draft1').innerHTML,/42\.90/);
 assert.match(a.el('draft1').innerHTML,/57\.10 below/);
 assert.match(a.el('preview1').textContent,/2 x 5 kg Beans/);
 a.run('nudge(1,0,-1)');
 assert.match(a.el('draft1').innerHTML,/21\.45/);
 assert.equal(a.calls.filter(c=>c.method==='POST').length,0);
});
test('incoming invoice without a staff request and uncertain packs stay out by default',async()=>{
 const fixture=structuredClone(DUE),s=fixture.suppliers[1];
 s.lines[0].expected_day='2026-12-14';
 s.lines[2].needs_order=true; s.lines[2].order_packs=6; s.lines[2].guide={cost:12,verify_pack:true};
 const a=page(async()=>[200,fixture],{owner:true});await a.run('dueScreen(1)');
 assert.doesNotMatch(a.run('orderText(1)'),/Honey jar|Shelf thing/);
 assert.match(a.app(),/Invoiced for Mon, 14 Dec/);
 a.run('setQty(1,2,2)');
 assert.match(a.el('draft1').innerHTML,/1 without cost/);
 assert.doesNotMatch(a.el('draft1').innerHTML,/below|reach the stated|24\.00/);
 a.run('setQty(1,0,1)');
 assert.match(a.run('orderText(1)'),/Honey jar/);
});
test('marking a staff request on order excludes prior edits and allows a deliberate new quantity',async()=>{
 const a=page(async(p,b)=>b?[200,{ok:true,request:{id:11,status:'on_order'}}]:[200,structuredClone(DUE)],{owner:true});
 await a.run('dueScreen(0)');a.run('setQty(1,1,3)');
 await a.run('reqStatus(11,"on_order")');
 assert.doesNotMatch(a.run('orderText(1)'),/Granola/);
 assert.equal(a.run('lineQty(DUE.suppliers[1],DUE.suppliers[1].lines[1],1)'),0);
 a.run('setQty(1,1,1)');assert.match(a.run('orderText(1)'),/1 x Granola/);
});
test('later dates read only the requested Melbourne day and keep uncertain timing separate',async()=>{
 const a=page(async(p)=>[200,{...structuredClone(DUE),date:p.split('date=')[1]}],{owner:true});
 await a.run('dueScreen(5)');
 assert.equal(a.run('DUE.date===melDate(5)'),true);
 assert.match(a.app(),/Schedule preview with current stock/);
 assert.equal(a.run('salesGuide({guide:{sold7:0,sold28:0}})'),"");
 assert.match(a.run('lineGuide({guide:{cover:1},planning_basis:"stock",on_hand:2},{lead_days:3,schedule_confirmed_on:"2026-12-01"})'),/less than lead time/);
 assert.doesNotMatch(a.run('lineGuide({guide:{cover:1},planning_basis:"stock",on_hand:2},{lead_days:3})'),/less than lead time/);
});

async function roomForm(hint) {
  const a=page(async(p,b)=>{
    if(p.startsWith('/order-items/storeroom')) return hint();
    if(p.startsWith('/order-items/search')) return [200,[{stock_item_id:17,name:'Pantry item',department:'Grocer'}]];
    if(p==='/order-requests'&&b) return [200,{ok:true,request:{id:19,name:'Pantry item',requested_by:b.by}}];
    return [200,{requests:[],staff:['Fern','Rach']}];
  });
  await a.run('lowScreen()');
  a.el('lowq').value='Pantry';
  await a.run('lowSearch()');
  return a;
}
test('enough stock found closes the form without adding a request or changing stock',async()=>{
  const a=await roomForm(()=>[200,{stock_item_id:17,units:7}]);
  await a.run('lowPick(0)');
  assert.match(a.el('low-room').innerHTML,/Check the storeroom/);
  assert.match(a.el('low-room').innerHTML,/7 units/);
  await a.run('lowSave(0)');
  await a.run('lowRoomChoice(true)');
  assert.match(a.app(),/No stock request added/);
  assert.ok(a.calls.every(c=>c.method==='GET'));
});
test('still low preserves staff details and adds a single discrepancy note',async()=>{
  const a=await roomForm(()=>[200,{stock_item_id:17,units:9}]);
  await a.run('lowPick(0)');
  a.el('low-qty').value='2';a.el('low-note').value='Looked out the back';
  a.run('lowRoomChoice(false)');
  assert.equal(a.el('low-names').hidden,false);
  await a.run('Promise.all([lowSave(1),lowSave(1)])');
  const post=a.calls.filter(c=>c.method==='POST');
  assert.equal(post.length,1);
  assert.equal(post[0].body.note,'Reported low despite Square showing 9 units. Looked out the back');
  assert.equal(post[0].body.qty_hint,'2');
  assert.equal(post[0].body.by,'Rach');
});
test('weak, mismatched and failed lookups let a genuine shortage through',async()=>{
  for(const hint of [()=>[503,{}],()=>[200,{stock_item_id:3,units:9}],()=>[200,{stock_item_id:17,units:1}],()=>{throw Error('offline')}]){
    const a=await roomForm(hint);
    await a.run('lowPick(0)');
    assert.equal(a.el('low-names').hidden,false);
    await a.run('lowSave(0)');
    assert.equal(a.calls.filter(c=>c.method==='POST').length,1);
  }
});
test('a late count cannot change a new view or save a stale selection',async()=>{
  let done;
  const a=await roomForm(()=>new Promise(resolve=>{done=resolve}));
  const lookup=a.run('lowPick(0)');
  await a.run('lowSave(0)');
  await a.run('lowScreen()');
  done([200,{stock_item_id:17,units:7}]);
  await lookup;
  assert.doesNotMatch(a.app(),/Check the storeroom/);
  assert.ok(a.calls.every(c=>c.method==='GET'));
});
test('do not lose long notes or reassign the name if a staff list refreshes',async()=>{
  const a=await roomForm(()=>[200,{stock_item_id:17,units:6}]);
  await a.run('lowPick(0)');
  a.run('lowRoomChoice(false); LOW.staff.reverse()');
  a.el('low-note').value='A'.repeat(300);
  await a.run('lowSave(1)');
  const call=a.calls.find(c=>c.method==='POST');
  assert.equal(call.body.by,'Rach');
  assert.equal(call.body.note,'A'.repeat(300));
});
test('a result for a cleared query cannot repopulate Running low',async()=>{
  let finish;
  const a=page(async(p)=>p.startsWith('/order-items/search')?new Promise(r=>{finish=r}):[200,{staff:['Fern'],requests:[]}]);
  await a.run('lowScreen()');
  a.el('lowq').value='pantry';
  const old=a.run('lowSearch()');
  a.el('lowq').value='';
  await a.run('lowSearch()');
  finish([200,[{stock_item_id:17,name:'Old item'}]]);
  await old;
  assert.equal(a.el('lowres').innerHTML,'');
});
