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
  // Keep archived ordering scenarios covered in this isolated fixture only.
  run(script.replace('const ORDER_GUIDE_ENABLED = false;', 'const ORDER_GUIDE_ENABLED = true;'));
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

// ---------- 5 Dec 2026 tab bar (Part 1): Today, Deliveries, Find, Stock, Josh. Only where screens open from changed.
function tabsPage({ owner = false, store = {}, today = false } = {}) {
  const elements = new Map(), calls = [], timers = [];
  const el = id => {
    if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, className: id === 'tab-josh' || id === 'home-btn' ? 'hidden' : '', disabled: false, attrs: {}, setAttribute(k, v) { this.attrs[k] = v; } });
    return elements.get(id);
  };
  const ls = { pd_key: 'd'.repeat(48), ...(owner ? { pd_owner: 'e'.repeat(48) } : {}), ...store };
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k in ls ? ls[k] : null), setItem: (k, v) => { ls[k] = String(v); }, removeItem: k => { delete ls[k]; } },
    window: { scrollTo() {} }, navigator: {},
    document: { getElementById: el, querySelector: () => null, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: (f, ms) => { timers.push({ f, ms }); return timers.length; }, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise,
    crypto: { randomUUID: () => 'op-' + Math.random().toString(36).slice(2) },
    fetch: async (url, opts = {}) => {
      const path = url.replace(/^https:\/\/[^/]+\/functions\/v1\/[^/]+/, '');
      calls.push({ path, method: opts.method || 'GET' });
      if (path.startsWith('/today')) {
        if (!today) return { ok: false, status: 404, json: async () => ({ error: 'not found' }) };
        const q = new URL('https://x' + path).searchParams, subs = ['/notes', '/deliveries', '/retail-lines', '/shift', `/calendar?from=${q.get('from')}&to=${q.get('to')}`];
        const parts = Object.fromEntries(subs.map(p => [p, { status: 200, body: answer(p) }]));
        return { ok: true, status: 200, json: async () => ({ ok: true, parts }) };
      }
      return { ok: true, status: 200, json: async () => answer(path) };
    },
  });
  function answer(path) {
      if (path.startsWith('/calendar?')) return {today:'2026-12-05',use_by:[],notes:[],shift:[]};
      return path === '/deliveries' ? { owner, staff: ['Fern'], cards: [{ source_id: 's1', supplier: 'Veg Co', invoice_date: '2026-12-04', tasks: [{ id: 1, kind: 'count', status: 'open', info: {} }] }] }
        : path === '/recent' ? { owner, items: [] }
        : path === '/recent-deliveries' ? { recent: [{ kind: 'invoice', id: 's1', supplier: 'Veg Co', depts: ['Grocer'], date: '2026-12-04', lines: 2, booked: 1 }], months: [] }
        : path === '/retail-lines' ? { cards: [{ source_id: 'r1', supplier: 'Gift Co', department: 'Gift Store', invoice_number: 'G1', invoice_date: '2026-12-03', open: 2, lines: [] }], staff: [] }
        : path === '/prices/all' ? { ok: true, rows: [{ d: 'Grocer', s: 'Fruit', i: 'Apples', p: 4.5, u: 'kg' }], checked_at: '2026-12-05T00:00:00Z' }
        : path === '/order-requests' ? { owner, staff: ['Fern'], requests: [] }
        : path === '/owner/cafe-lines' ? { cards: [] }
        : path.startsWith('/owner/due-today') ? { date: '2026-12-05', suppliers: [{ supplier: 'PFD', cutoff_at: new Date(Date.now() + 3600e3).toISOString(), lines: [] }, { supplier: 'Istra', cutoff_at: new Date(Date.now() - 3600e3).toISOString(), lines: [] }, { supplier: 'Bakery', cutoff_at: null, lines: [] }] }
        : path === '/claims' ? { owner, staff: ['Fern'], claims: [{ id: 1, status: 'open' }, { id: 2, status: 'closed' }, { id: 3, status: 'waiting' }] }
        : path === '/notes' ? { owner, staff: ['Fern'], today: '2026-12-06', open: [{ id: 7, kind: 'heads_up', body: 'Till 2 sticky', department: 'Grocer', created_by: 'Fern', created_at: '2026-12-06T00:00:00Z' }], done_today: [] } : {};
  }
  const run = s => vm.runInContext(s, ctx);
  run(script);
  return { run, el, calls, ls, timers, app: () => el('app').innerHTML };
}
const tick = async (n = 6) => { for (let i = 0; i < n; i++) await new Promise(r => setImmediate(r)); };

test('tabs: the app opens on Today with notes and a Deliveries to finish bar that counts tags, counts and retail matches', async () => {
  const a = tabsPage(); await tick();
  assert.equal(a.run('TAB'), 'today');
  assert.equal(a.el('tab-today').className, 'on');
  assert.doesNotMatch(a.app(), /This shift/);
  assert.match(a.app(), /id="labels"[\s\S]*id="donetoday"/);
  assert.doesNotMatch(a.app(), /id="dlv"|id="retail"|id="finish"/, 'the list itself is on the Deliveries tab');
  assert.match(a.el('dlv-bar').innerHTML, /onclick="openDlvList\(\)">3 jobs on 2 deliveries to finish<small>Opens the Deliveries tab<\/small>/);
  assert.doesNotMatch(a.el('work-summary').innerHTML, /Match products/, 'the bar covers retail matches');
  assert.doesNotMatch(a.app(), /New delivery|Recent deliveries|Shelf prices|Running low/);
});

test('Deliveries tab: Deliveries to finish sits at the very top, above New delivery, with one count', async () => {
  const a = tabsPage(); await tick();
  await a.run('openDlvList()'); await tick(10);
  assert.equal(a.run('TAB'), 'deliveries');
  const h = a.app();
  assert.ok(h.indexOf('id="finish"') < h.indexOf('<h2>New delivery</h2>'), 'above New delivery');
  const f = a.el('finish').innerHTML;
  assert.match(f, /<h2 id="finish-head">Deliveries to finish \(2\)<\/h2><div class="grid">/);
  assert.doesNotMatch(f, /<details|<summary/, 'never folded away');
  assert.match(f, /openWork\('delivery',&quot;s1&quot;\)"><b>Veg Co<\/b>[\s\S]*1 to count/);
  assert.match(f, /openWork\('retail',&quot;r1&quot;\)"><b>Gift Co<\/b> · Gift Store[\s\S]*2 to match/);
});

test('Deliveries tab: Deliveries to finish is hidden when nothing is waiting, and a failed read says so', async () => {
  const a = tabsPage(); await tick();
  await a.run('goTab("deliveries")'); await tick(10);
  a.run('DLV.cards=[]; RETAIL.cards=[]; drawFinish()');
  assert.equal(a.el('finish').innerHTML, '');
  await a.run('fetchDeliveries=async()=>false; loadDeliveries()');
  assert.match(a.el('finish').innerHTML, /Couldn&#39;t load deliveries to finish[\s\S]*loadDeliveries\(\)">Try again/);
});

test('Deliveries to finish: oldest invoice first (Josh, 19 Dec), the 3 oldest shown, newer ones under Show N more', async () => {
  const a = tabsPage(); await tick();
  await a.run('goTab("deliveries")'); await tick(10);
  const job = '{id:1,kind:"tag",status:"open",info:{}}';
  a.run(`DLV.cards=[["A","2026-12-10"],["B","2026-12-15"],["C","2026-12-12"],["D","2026-12-14"]].map(([s,d])=>({source_id:s,supplier:"Sup "+s,invoice_date:d,tasks:[${job}]}));
    RETAIL.cards=[{source_id:"R",supplier:"Sup R",department:"Gift Store",invoice_number:"G",invoice_date:"2026-12-13",open:1,lines:[]}]; drawFinish()`);
  const f = a.el('finish').innerHTML;
  assert.match(f, /Deliveries to finish \(5\)/);
  const order = ['Sup A', 'Sup C', 'Sup R', 'Sup D', 'Sup B'].map(x => f.indexOf(x));
  assert.deepEqual([...order].sort((x, y) => x - y), order, 'oldest invoice first');
  const fold = f.indexOf('<details class="work-fold finish-more" data-k="more"><summary>Show 2 more</summary>');
  assert.ok(fold > f.indexOf('Sup R') && fold < f.indexOf('Sup D'), 'only the two newest are folded');
  a.run('DLV.cards=DLV.cards.slice(0,2); drawFinish()');
  assert.doesNotMatch(a.el('finish').innerHTML, /<details/, 'no drop-down for 3 or fewer');
});

test('tabs: Deliveries has New delivery (department picker), Recent deliveries with department buttons, and no claims button', async () => {
  const a = tabsPage(); await tick();
  await a.run('goTab("deliveries")'); await tick();
  const h = a.app();
  assert.equal(a.el('tab-deliveries').className, 'on');
  assert.match(h, /<h2>New delivery<\/h2>/);
  for (const d of ['Garden', 'Gift Store', 'Grocer']) assert.match(h, new RegExp(`data-d="${d}" onclick="S.dept='${d}';supplierScreen\\(\\)"`));
  assert.match(h, /id="rd-All"[\s\S]*id="rd-Cafe"/);
  assert.match(a.el('recent').innerHTML, /Veg Co/);
  assert.doesNotMatch(h, /claimsScreen|claimReport/);
});

test('tabs: Find shows Shelf prices under a Produce / Garden chip row (Gift Store hidden) and remembers the chip', async () => {
  const a = tabsPage(); await tick();
  await a.run('goTab("find")'); await tick();
  let h = a.app();
  assert.match(h, /id="fc-produce" class="primary small"/);
  assert.match(h, /id="fc-garden" class="secondary small"/);
  assert.doesNotMatch(h, /Gift Store/, 'Gift Store chip hidden for now');
  assert.match(h, /<h2>Shelf prices<\/h2>/);
  assert.match(a.el('pres').innerHTML, /Apples/);
  assert.doesNotMatch(h, /onclick="homeScreen\(\)">Back/, 'a tab root has no Back');
  await a.run('findPick("garden")'); await tick();
  h = a.app();
  assert.match(h, /id="fc-garden" class="primary small"/);
  assert.match(h, /<h2>Garden<\/h2>/);
  assert.equal(a.ls.pd_find, 'garden');
  assert.equal(a.calls.filter(c => c.path === '/prices/all').length, 1, 'Garden does not read the produce list');
  assert.equal(a.calls.filter(c => c.path === '/garden/catalogue').length, 1, 'Garden reads its own catalogue (Part 2, test/garden-ui.test.mjs)');
  // same device later: Find opens on the chip used last
  const b = tabsPage({ store: { pd_find: 'garden' } }); await tick();
  await b.run('goTab("find")'); await tick();
  assert.match(b.app(), /<h2>Garden<\/h2>/);
  assert.ok(b.calls.some(c => c.path === '/garden/catalogue'));
  // an unknown or hidden chip falls back to Produce
  const c = tabsPage({ store: { pd_find: 'gift' } }); await tick();
  await c.run('goTab("find")'); await tick();
  assert.match(c.app(), /<h2>Shelf prices<\/h2>/);
});

test('tabs: Stock opens Running low', async () => {
  const a = tabsPage(); await tick();
  await a.run('goTab("stock")'); await tick();
  assert.match(a.app(), /<h2>Running low<\/h2>/);
  assert.equal(a.el('tab-stock').className, 'on');
  assert.equal(a.run('SCREEN'), 'low');
});

test('tabs: Josh tab is hidden without the owner flag, and opening it anyway goes back to Today', async () => {
  const a = tabsPage(); await tick();
  assert.match(a.el('tab-josh').className, /hidden/);
  await a.run('goTab("josh")'); await tick();
  assert.match(a.el('tab-josh').className, /hidden/);
  assert.equal(a.run('TAB'), 'today');
  assert.doesNotMatch(a.el('own-josh').innerHTML + a.el('own-needs').innerHTML, /price decisions|café lines|orders due|supplier claims/);
  assert.ok(!a.calls.some(c => c.path.startsWith('/owner')), 'no owner route called');
});

test('tabs: Josh tab is shown once the server confirms the owner key, with verified Josh tools', async () => {
  const a = tabsPage({ owner: true }); await tick();
  assert.doesNotMatch(a.el('tab-josh').className, /hidden/);
  await a.run('goTab("josh")'); await tick();
  assert.equal(a.el('tab-josh').className, 'on');
  assert.match(a.el('own-josh').innerHTML, /onclick="joshScreen\(\)">price decisions/);
  const n = a.el('own-needs').innerHTML;
  assert.match(n, /onclick="cafeScreen\(\)">café lines/);
  assert.match(n, /Check stock requests/);
  assert.doesNotMatch(n, /claimsScreen/, 'claims button removed 18 Dec 2026');
});

test('tabs: Back from a screen returns to the tab it was opened from', async () => {
  const a = tabsPage(); await tick();
  await a.run('goTab("deliveries")'); await tick();
  await a.run('claimsScreen()'); await tick();
  await a.run('homeScreen()'); await tick();          // the claims screen's Back
  assert.match(a.app(), /<h2>New delivery<\/h2>/);
  await a.run('goTab("today")'); await tick();
  await a.run('deliveryScreen("s1")');
  await a.run('homeScreen()'); await tick();          // "Done for now"
  assert.match(a.app(), /Notes for next shift/);
});

test('tabs: photo capture and the line check hide the tab bar and bring back the header Home button', async () => {
  const a = tabsPage(); await tick();
  assert.equal(a.el('tabs').className, ''); assert.equal(a.el('home-btn').className, 'hidden');
  a.run('S.supplier = "Veg Co"; photoScreen()');
  assert.equal(a.el('tabs').className, 'hidden'); assert.equal(a.el('home-btn').className, '');
  a.run('supplierScreen()');
  assert.equal(a.el('tabs').className, '', 'tab bar back once the task is left');
  a.run('linesScreen({ id: "r1", supplier: "Veg Co", extraction: { lines: [] } })');
  assert.equal(a.el('tabs').className, 'hidden');
});

test('tabs: unsent photos go to Today, where the Resume note is', async () => {
  const a = tabsPage(); await tick();
  await a.run('goTab("deliveries")'); await tick();
  a.run('S.supplier = "Veg Co"; S.dept = "Grocer"; S.photos = ["data:image/jpeg;base64,AAA"]; photoScreen()');
  await a.run('supplierScreen()'); await a.run('homeScreen()'); await tick();   // Back, Back
  assert.equal(a.run('TAB'), 'today');
  assert.match(a.app(), /Unsent photos<\/b> for Veg Co/);
});

test('tabs: the 15-minute idle return goes to Today, never during the line check', async () => {
  const a = tabsPage(); await tick();
  await a.run('goTab("stock")'); await tick();
  a.run('idle()');
  const t = a.timers.filter(x => x.ms === 15 * 60 * 1000).at(-1);
  assert.ok(t, '15-minute timer set');
  await t.f(); await tick();
  assert.equal(a.run('TAB'), 'today');
  assert.match(a.app(), /Notes for next shift/);
  await a.run('goTab("find")'); await tick();
  a.run('S.receipt = "r1"; idle()');
  await a.timers.filter(x => x.ms === 15 * 60 * 1000).at(-1).f(); await tick();
  assert.equal(a.run('TAB'), 'find', 'line check open: idle does nothing');
});

// ---------- 5 Dec 2026 review: Josh tab counts and instant buttons; Supplier claims at the top of Deliveries
test('Josh tab: buttons show at once on a confirmed owner device, with stock requests, no claims button, and a More row', async () => {
  const a = tabsPage({ owner: true }); await tick();
  a.run('goTab("josh")');   // no tick: the buttons must already be there before /deliveries answers
  assert.match(a.el('own-josh').innerHTML, /onclick="joshScreen\(\)">price decisions/);
  assert.match(a.el('own-needs').innerHTML, /Check stock requests/);
  assert.match(a.el('own-more').innerHTML, /More[\s\S]*notesHistory\(\)">Shift notes history[\s\S]*id="g-review-btn"/);
  assert.doesNotMatch(a.el('own-needs').innerHTML, /notesHistory|gardenReview/, 'the two newer buttons sit in More, not the main four');
  await tick();
  assert.doesNotMatch(a.el('own-needs').innerHTML+a.el('own-more').innerHTML,/dueScreen|calScreen|orders due|Supplier calendar/i);
  await a.run('Promise.all([dueScreen(),calScreen(),dueCount(VIEW),copyOrder(0)])');
  assert.ok(!a.calls.some(c=>/due-today|supplier-schedules/.test(c.path)));
  assert.doesNotMatch(a.run('reqWho({expected_day:"2026-12-14",requested_by:"Pat"})'),/Expected|check delivery/);
  assert.doesNotMatch(a.el('own-needs').innerHTML, /claims-btn|claimsScreen/, 'no claims button');
  assert.ok(!a.calls.some(c => c.path === '/claims'), 'no claims count read');
});

test('Josh tab: Price decisions reuses the Josh tab read of /deliveries instead of loading it again', async () => {
  const a = tabsPage({ owner: true }); await tick();
  await a.run('goTab("josh")'); await tick();
  const before = a.calls.filter(c => c.path === '/deliveries').length;
  await a.run('joshScreen()'); await tick();
  assert.equal(a.calls.filter(c => c.path === '/deliveries').length, before);
  assert.match(a.app(), /<h2>Price decisions<\/h2>/);
});

test('Josh tab: a staff device still calls no owner route and no claims count', async () => {
  const a = tabsPage(); await tick();
  await a.run('goTab("josh")'); await tick();
  assert.ok(!a.calls.some(c => c.path.startsWith('/owner')), 'no owner route');
  assert.equal(a.el('own-more').innerHTML, '', 'no More row');
});

test('Deliveries: no Supplier claims button (trial ended 18 Dec 2026, no claims logged)', async () => {
  const a = tabsPage(); await tick();
  await a.run('goTab("deliveries")'); await tick();
  const h = a.app();
  assert.ok(h.indexOf('New delivery') < h.indexOf('id="rd-head"'));
  assert.doesNotMatch(h, /claimsScreen|claimReport|Supplier claims/);
});

test('Retail deliveries to finish: open lines offer Match and Set up only, no Ask Josh; With Josh lines still say so', async () => {
  const a = tabsPage(); await tick();
  a.run(`RETAIL = { staff: ['Fern'], cards: [{ source_id: 'r9', supplier: 'Gift Co', department: 'Gift Store', invoice_number: 'G9', invoice_date: '2026-12-03', open: 1,
    lines: [{ unmatched_id: 5, description: 'Candle', qty: 2, unit: 'each', status: 'open' }, { unmatched_id: 6, description: 'Vase', qty: 1, unit: 'each', status: 'with_josh' }] }] }`);
  a.run('retailScreen("r9")');
  const h = a.app();
  assert.match(h, /Find the product/);
  assert.match(h, /It’s a new product/);
  assert.doesNotMatch(h, /Ask Josh|'josh'\)/);
  assert.match(h, /With Josh/);
});

// ---------- 6 Dec 2026: Today in one request (/today, Edge v36), saved copy drawn at once
test('Today: one /today request instead of five when the server has it', async () => {
  const a = tabsPage({ today: true }); await tick(10);
  const gets = a.calls.filter(c => c.method === 'GET').map(c => c.path.replace(/\?.*/, ''));
  // v52: retail matching is read beside the bundle (never inside it), so it can't hold up the rest of Today.
  assert.deepEqual(gets.sort(), ['/retail-lines', '/today']);
  assert.match(a.calls.find(c => c.path.startsWith('/today')).path, /skip=\/retail-lines/);
  assert.match(a.el('dlv-bar').innerHTML, /3 jobs on 2 deliveries to finish/);
  assert.match(a.el('notes').innerHTML, /Till 2 sticky/);
  assert.ok(a.ls.pd_today, 'saved on the device');
});

test('Today: an older server without /today falls back to the separate requests', async () => {
  const a = tabsPage(); await tick(10);
  const gets = a.calls.map(c => c.path.replace(/\?.*/, ''));
  for (const p of ['/today', '/notes', '/deliveries', '/retail-lines', '/shift', '/calendar']) assert.ok(gets.includes(p), p);
  assert.match(a.el('dlv-bar').innerHTML, /3 jobs on 2 deliveries to finish/);
});

test('Today: a saved copy from this device is drawn at once with Updating…, then refreshed; a change drops it', async () => {
  const a = tabsPage({ today: true }); await tick(10);
  const saved = a.ls.pd_today;
  const b = tabsPage({ today: true, store: { pd_today: saved } });
  // before any reply: drawn from the saved copy
  await tick(2);
  assert.match(b.el('dlv-bar').innerHTML, /3 jobs on 2 deliveries to finish/);
  await tick(10);
  assert.equal(b.el('today-upd').innerHTML, '', 'Updating… cleared after the fresh reply');
  assert.equal(b.calls.filter(c => c.path.startsWith('/today')).length, 1);
  await b.run('api("/notes", { method: "POST", body: "{}" })');
  assert.equal(b.ls.pd_today, undefined, 'POST drops the saved Today');
});

test('Today: a saved copy older than 12 hours, or from another key, is not used', async () => {
  const a = tabsPage({ today: true }); await tick(10);
  const s = JSON.parse(a.ls.pd_today);
  const old = JSON.stringify({ ...s, at: Date.now() - 13 * 3600e3 }), other = JSON.stringify({ ...s, who: 'oXXXXXX' });
  for (const pd_today of [old, other]) {
    const b = tabsPage({ store: { pd_today } }); await tick(1);
    assert.doesNotMatch(b.el('today-upd').innerHTML, /Updating/);
  }
});

test('Today task sections use existing reads, distinguish errors from zero and highlight due dates', async () => {
  const a = tabsPage({today:true}); await tick();
  assert.equal(a.calls.length,2,'the bundle plus retail matching beside it');
  assert.doesNotMatch(a.app(),/shift-links|week-fold|Produce prices|Customer enquiries/);
  assert.match(a.app(),/id="calstrip"[\s\S]*calendarScreen\(\)">Open calendar[\s\S]*goTab\('stock'\)">Low stock[\s\S]*Notes for next shift/);
  assert.match(a.el('calstrip').innerHTML,/Coming up[\s\S]*class="mini-day"/);
  assert.equal((a.el('calstrip').innerHTML.match(/data-day=/g)||[]).length,42);
  assert.match(a.el('dlv-bar').innerHTML,/3 jobs on 2 deliveries to finish/);
  a.run('NOTES.open=[{id:2,kind:"use_soon",use_by:melDate(-1),item:"Cream",created_by:"Fern",created_at:"2026-12-02T00:00:00Z"}];drawNotes()');
  assert.match(a.el('notes').innerHTML,/Past use-by/);
  await a.run('fetchDeliveries=async()=>false; loadDeliveries()');
  assert.match(a.el('dlv-bar').innerHTML,/Couldn&#39;t load deliveries to finish[\s\S]*Try again/);
  await a.run('fetchDeliveries=async()=>{DLV.cards=[];return true}; loadDeliveries()');
  assert.match(a.el('dlv-bar').innerHTML,/2 jobs on 1 delivery to finish/,"retail matches still count");
  await a.run('workState.retail=[]; loadDeliveries()');
  assert.equal(a.el('dlv-bar').innerHTML,'',"no bar when nothing is waiting");
});
test('stock requests filter locally by supplier and product, without hiding enquiries', async () => {
  const a = tabsPage(); await tick(); a.run('goTab("stock")'); await tick();
  assert.ok(a.app().indexOf('id="enqlist"') < a.app().indexOf('id="lowlist"'));
  const calls = a.calls.length;
  a.run('LOW.requests=[{id:1,name:"Apples",supplier:"Farm",requested_at:"2026-12-04"},{id:2,name:"Bread",requested_at:"2026-12-04"}]');
  for(const term of ['FARM','ppl']){
    a.el('stock-filter').value = term; a.run('drawLowList()');
    assert.match(a.el('lowlist').innerHTML,/Apples/);
    assert.doesNotMatch(a.el('lowlist').innerHTML,/Bread/);
  }
  a.el('stock-filter').value = 'zzz'; a.run('drawLowList()');
  assert.match(a.el('lowlist').innerHTML,/No matching/);
  a.el('stock-filter').value = '';
  a.el('request-view').value = 'missing';
  a.run('LOW.owner=true;drawLowList()');
  assert.match(a.el('lowlist').innerHTML,/Bread/);
  assert.doesNotMatch(a.el('lowlist').innerHTML,/Apples/);
  a.el('request-view').value = 'old';
  a.run('LOW.requests[0].status="open";LOW.requests[0].requested_at=new Date(Date.now()-8*86400000).toISOString();drawLowList()');
  assert.match(a.el('lowlist').innerHTML,/8 days/);
  assert.doesNotMatch(a.el('lowlist').innerHTML,/Bread/);
  assert.equal(a.calls.length,calls);
});
test('setup and Square queues stay separate, including after a failure or late response', async () => {
  const a = tabsPage({owner:true}); await tick();
  a.run(`const realApi=api; api=async(path,...args)=>path==="/owner/needs"?{ok:true,body:[{}]}:path==="/owner/awaiting"?{ok:true,body:[{days_waiting:6},{}]}:path==="/owner/awaiting-retail"?{ok:true,body:[]}:realApi(path,...args);goTab("josh")`);
  await tick();
  assert.equal(a.run('JOSH_N.setup'),1);
  assert.equal(a.run('JOSH_N.square'),2);
  assert.match(a.run('JOSH_N.squareHelp'),/6d/);
  assert.equal(a.run('JOSH_N.price'),0);
  a.run('api=realApi; goTab("josh")'); await tick();
  assert.equal(a.run('JOSH_N.square'),false);
  assert.equal(a.run('JOSH_N.setup'),false);
  await a.run('api=async()=>({ok:true,body:[{}]});squareCount(VIEW-1)');
  assert.equal(a.run('JOSH_N.square'),false);
});
test('tab and idle navigation protect shift forms while explicit discard still works', async () => {
  const a = tabsPage(); await tick();
  for (const screen of ['note-form','claim-form','enq-form','cal-form','cal-edit','use-by']){
    a.run('UBF={picks:{1:"2026-12-12"},saved:{}};confirm=()=>false;SCREEN='+JSON.stringify(screen)+';TAB="stock";goTab("find");idle()');
    a.timers.at(-1).f();
    assert.equal(a.run('TAB'),'stock');
  }
  a.run('confirm=()=>true;goTab("find")');
  assert.equal(a.run('TAB'),'find');
});

test("owner inbox is gated, escaped, actionable and never clears on failure",async()=>{
  const staff=tabsPage();await tick();
  await staff.run("inboxLoad()");
  assert.ok(!staff.calls.some(c=>c.path==="/owner/grocer-inbox"));
  const a=tabsPage({owner:true});await tick();
  a.run(`const beforeInbox=api; api=async(path,...args)=>path==="/owner/grocer-inbox"?{ok:true,body:{items:[
    {kind:"earlier",day:"2026-10-01",title:"<b>Honey</b>",detail:"A&B",request_id:4},
    {kind:"expected",day:"2026-12-14",title:"Quark",request_id:9},
    {kind:"held",title:"Held invoice",detail:"Check original"}]}}:beforeInbox(path,...args);
    goTab("josh")`);await tick();
  const html=a.el("grocer-inbox").innerHTML;
  assert.match(html,/2 to check/);
  assert.match(html,/&lt;b&gt;Honey&lt;\/b&gt;/);
  assert.match(html,/inboxRequest\(4\)/);
  assert.doesNotMatch(html,/incoming delivery|Quark/);
  assert.match(html,/inboxDelivery\(1\)/);
  await a.run('api=async()=>({ok:false,status:500});inboxLoad()');
  assert.match(a.el("grocer-inbox").innerHTML,/Try again/);
  assert.doesNotMatch(a.el("grocer-inbox").innerHTML,/No exceptions/);
});
test("owner inbox ignores late replies after leaving Josh",async()=>{
  const a=tabsPage({owner:true});await tick();
  a.run('let respond;api=()=>new Promise(r=>respond=r);inboxLoad();VIEW++;respond({ok:true,body:{items:[{kind:"age",title:"late item"}]}})');
  await tick();assert.doesNotMatch(a.el("grocer-inbox").innerHTML,/late item/);
});
test("expected deliveries need an explicit quantity before copying an order",async()=>{
  const a=tabsPage({owner:true});await tick();
  a.run(`DUE={date:"2026-12-12",suppliers:[{supplier:"Dairy",lines:[{name:"Quark",stock_item_id:1,needs_order:true,order_packs:6,requests:[{id:2,status:"open",expected_day:"2026-12-14"}]}]}]}`);
  assert.doesNotMatch(a.run("orderText(0)"),/Quark/);
  a.run('setQty(0,0,"3")');
  assert.match(a.run("orderText(0)"),/3 x Quark/);
  a.run('setQty(0,0,"0")');
  assert.doesNotMatch(a.run("orderText(0)"),/Quark/);
});

test('Waiting-only invoices never displace staff work, even when newer', async () => {
  const a = tabsPage(); await tick();
  await a.run('goTab("deliveries")'); await tick(10);
  a.run(`RETAIL.cards=["with_josh","setting_up","with_josh"].map((status,i)=>({supplier:"Pending"+i,invoice_date:"2026-12-15",open:0,lines:[{status}]})); drawFinish()`);
  const f = a.el('finish').innerHTML;
  assert.match(f,/Deliveries to finish \(1\)[\s\S]*Veg Co[\s\S]*<details class="work-fold finish-more" data-k="waiting"><summary>Waiting on Josh or setup \(3\)[\s\S]*With Josh[\s\S]*Product setup pending/);
  assert.doesNotMatch(f,/Show .* more/);
  a.run('DLV.cards=[]; RETAIL.cards[0].open=1; drawFinish()');
  assert.match(a.el('finish').innerHTML,/Pending0[\s\S]*1 to match[\s\S]*Waiting on Josh or setup \(2\)/);
  assert.equal(a.el('finish').innerHTML.split('Pending0').length,2);
});

test('Carried-over work is never folded under Show more and keeps the oldest-first order, once each; closed tasks and unknown ages ignored', async () => {
  const a = tabsPage(); await tick();
  await a.run('goTab("deliveries")'); await tick(10);
  // Vendor0: 2 days (carried). Vendor1: its 4-day count is done, tag 1 day -> not carried. Vendor4: 5 days (overdue).
  // Vendor2/3/5: fresh. Vendor6: no age known -> never counted as carried.
  const ages = [2, 1, 0, 0, 5, 0, null];
  a.run(`RETAIL.cards=[]; DLV.cards=${JSON.stringify(ages)}.map((d,i)=>({source_id:"v"+i,supplier:"Vendor"+i,invoice_date:"2026-12-1"+i,
    tasks:[{kind:"tag",status:"open",age_days:d??undefined},{kind:"count",status:i===1?"done":"open",age_days:i===1?4:(d??undefined)}]})); drawFinish()`);
  const f = a.el('finish').innerHTML, at = x => f.indexOf('>' + x + '<');
  assert.match(f, /Deliveries to finish \(7\)/);
  // oldest invoice first throughout; shown down to the last carried-over card (Vendor4), then Show 2 more (5, 6)
  const order = ['Vendor0', 'Vendor1', 'Vendor2', 'Vendor3', 'Vendor4', 'Vendor5', 'Vendor6'].map(at);
  assert.deepEqual([...order].sort((x, y) => x - y), order);
  assert.ok(f.indexOf('Show 2 more') > at('Vendor4') && f.indexOf('Show 2 more') < at('Vendor5'));
  assert.match(f, /Vendor0[\s\S]*Carried over[\s\S]*Vendor4[\s\S]*Overdue · 5 days/);
  for (const v of ['Vendor0', 'Vendor4']) assert.equal(f.split('>' + v + '<').length, 2, v + ' appears once');
  assert.equal((f.match(/Carried over|Overdue/g) || []).length, 2);
});

test('Today: one retail invoice with 3 matches gives a next job that opens matching', async () => {
  const a = tabsPage(); await tick();
  a.run('var opened=[]; retailScreen=(sid)=>opened.push(sid); deliveryScreen=(sid)=>opened.push("d:"+sid)');
  a.run('workState={view:VIEW,open:[],retail:[{source_id:"r1",supplier:"Gift Co",open:3,invoice_date:"2026-12-03"}]}; workUpdate("labels",0)');
  assert.match(a.el('shift-next').innerHTML, /Match products · Gift Co/);
  a.run('startShiftJob()');
  assert.deepEqual([...a.run('opened')], ['r1']);
});

test('Today next job: pending-only and practice never offered; resume and due dates keep priority; mixed failed reads', async () => {
  const a = tabsPage(); await tick();
  const job = (w) => a.run(`nextShiftJob(${w})?.title`);
  assert.equal(job('{open:[],retail:[{source_id:"p",supplier:"Pend",open:0}]}'), undefined, 'pending only');
  assert.equal(job('{open:[{source_id:"x",practice:true,supplier:"Prac",tasks:[{kind:"tag",status:"open",age_days:9}]}],retail:[]}'), undefined, 'practice only');
  const fresh = '{source_id:"f",supplier:"Fresh",tasks:[{kind:"tag",status:"open",age_days:0}]}';
  const old = '{source_id:"o",supplier:"Old",tasks:[{kind:"count",status:"open",age_days:3}]}';
  const ret = '{source_id:"r",supplier:"Shop",open:2,invoice_date:"2026-12-01"}';
  assert.equal(job(`{open:[${fresh},${old}],retail:[${ret}]}`), 'Carried over · Old');
  assert.equal(job(`{open:[${fresh}],retail:[${ret}]}`), 'Start next delivery · Fresh');
  assert.equal(job(`{open:undefined,retail:[${ret}]}`), 'Match products · Shop', 'deliveries read failed: retail still offered');
  assert.equal(job(`{open:[${fresh}],retail:[]}`), 'Start next delivery · Fresh', 'retail read failed: deliveries still offered');
  const newer = '{source_id:"n",supplier:"Newer",invoice_date:"2026-12-18",tasks:[{kind:"tag",status:"open",age_days:0}]}';
  const older = '{source_id:"e",supplier:"Earlier",invoice_date:"2026-12-17",tasks:[{kind:"tag",status:"open",age_days:0}]}';
  assert.equal(job(`{open:[${newer},${older}],retail:[]}`), 'Start next delivery · Earlier', 'same order as the list: oldest invoice first');
  const old2 = '{source_id:"o2",supplier:"Old2",invoice_date:"2026-12-10",tasks:[{kind:"tag",status:"open",age_days:2}]}';
  const old9 = '{source_id:"o9",supplier:"Old9",invoice_date:"2026-12-12",tasks:[{kind:"tag",status:"open",age_days:9}]}';
  assert.equal(job(`{open:[${old9},${old2}],retail:[]}`), 'Carried over · Old2', 'carried over: oldest invoice first, like the list');
  a.run(`workState={view:VIEW}; RETAIL.cards=[${ret}]`);
  assert.equal(job(`{open:[${old}],retail:RETAIL.cards,resume:RETAIL.cards[0]}`), 'Resume · Shop');
  a.run('NOTES.open=[{id:9,item:"Milk",use_by:melDate(0)}]');
  assert.equal(job(`{dates:[9],open:[${old}],retail:[${ret}]}`), 'Check use-by · Milk');
});

test('Leaving a job returns to the same tab, open folds and scroll position; a tab change forgets it', async () => {
  const a = tabsPage(); await tick();
  await a.run('goTab("deliveries")'); await tick(10);
  a.run(`var scrolled=null; window.scrollY=640; window.scrollTo=(x,y)=>{scrolled=y};
    var more={open:true,dataset:{k:"more"}}, waiting={open:false,dataset:{k:"waiting"}};
    document.querySelectorAll=(q)=>q.includes("details[data-k]")?[more,waiting]:[];
    var reopened=[]; document.querySelector=(q)=>{ if(q.includes('data-k="more"')){ reopened.push("more"); return {open:false}; } return null; };
    deliveryScreen=()=>{}; openWork("delivery","s1")`);
  assert.equal(a.run('PLACE.tab'), 'deliveries');
  await a.run('homeScreen()'); await tick(10);
  assert.deepEqual([...a.run('reopened')], ['more']);
  assert.equal(a.run('scrolled'), 640);
  assert.equal(a.run('PLACE'), null, 'restored once');
  a.run('openWork("delivery","s1")'); a.run('goTab("today")');
  assert.equal(a.run('PLACE'), null);
});

test('Today warns independently on a retail failure and clears after retry', async () => {
  const a = tabsPage(); await tick();
  await a.run('const realApi=api; api=async()=>({ok:false,status:500}); READS=new Map(); loadRetail()');   // a new read that fails
  assert.match(a.el('retail-warning').innerHTML,/retail matches[\s\S]*loadRetail\(\)">Try again/);
  assert.match(a.el('dlv-bar').innerHTML,/1 job on 1 delivery/);
  a.run('dlvBar([])');
  assert.equal(a.el('dlv-bar').innerHTML,'');
  assert.match(a.el('retail-warning').innerHTML,/Try again/);
  await a.run('api=realApi; loadRetail()');
  assert.equal(a.el('retail-warning').innerHTML,'');
  assert.match(a.el('dlv-bar').innerHTML,/2 jobs on 1 delivery/);
});
