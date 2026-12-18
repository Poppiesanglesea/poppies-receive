// 17 Dec 2026 performance pass (v52): Today no longer waits on retail, shared reads with write invalidation, the saved
// Today copy under out-of-order replies, and the next job held until its priority is known. Synthetic fixtures only.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const tick = async (n = 8) => { for (let i = 0; i < n; i++) await new Promise(r => setImmediate(r)); };
const melToday = () => new Intl.DateTimeFormat('en-CA', { timeZone: 'Australia/Melbourne' }).format(new Date());

// Every request waits until the test answers it (hold) or is answered at once from answer(); requests can be answered
// in any order, fail, or never come back.
function harness({ owner = false, store = {}, hold = () => false, server = 'v52', data = {} } = {}) {
  const elements = new Map(), calls = [], timers = [];
  const el = id => {
    if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, className: '', disabled: false, attrs: {}, setAttribute(k, v) { this.attrs[k] = v; } });
    return elements.get(id);
  };
  const ls = { pd_key: 'd'.repeat(48), ...(owner ? { pd_owner: 'e'.repeat(48) } : {}), ...store };
  const D = {
    notes: { owner, staff: ['Fern'], today: melToday(), open: [{ id: 7, kind: 'heads_up', body: 'Till 2 sticky', department: 'Grocer', created_by: 'Fern', created_at: '2026-12-06T00:00:00Z' }], done_today: [] },
    deliveries: { owner, staff: ['Fern'], cards: [{ source_id: 's1', supplier: 'Veg Co', invoice_date: '2026-12-04', tasks: [{ id: 1, kind: 'count', status: 'open', age_days: 0, info: {} }] }] },
    retail: { cards: [{ source_id: 'r1', supplier: 'Gift Co', department: 'Gift Store', invoice_number: 'G1', invoice_date: '2026-12-03', open: 2, lines: [] }], staff: [] },
    ...data,
  };
  function answer(path) {
    const p = path.replace(/\?.*/, '');
    if (p === '/calendar') return { today: melToday(), use_by: [], notes: [], shift: [] };
    return p === '/notes' ? D.notes : p === '/deliveries' ? D.deliveries : p === '/retail-lines' ? D.retail
      : p === '/recent' ? { owner, items: [] } : p === '/recent-deliveries' ? { recent: [], months: [] } : p === '/shift' ? { labels: [] } : {};
  }
  function bundle(path) {
    const q = new URL('https://x' + path).searchParams, skip = server === 'v52' ? (q.get('skip') || '').split(',') : [];
    const subs = ['/notes', '/deliveries', '/retail-lines', '/shift'].filter(p => !skip.includes(p)).concat(`/calendar?from=${q.get('from')}&to=${q.get('to')}`);
    return { ok: true, parts: Object.fromEntries(subs.map(p => [p, { status: 200, body: JSON.parse(JSON.stringify(answer(p))) }])) };
  }
  const reply = (status, body) => ({ ok: status >= 200 && status < 300, status, json: async () => body });
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k in ls ? ls[k] : null), setItem: (k, v) => { ls[k] = String(v); }, removeItem: k => { delete ls[k]; } },
    window: { scrollTo() {} }, navigator: {},
    document: { getElementById: el, querySelector: () => null, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: (f, ms) => { timers.push({ f, ms }); return timers.length; }, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise,
    crypto: { randomUUID: () => 'op-' + Math.random().toString(36).slice(2) },
    fetch: (url, opts = {}) => {
      const path = url.replace(/^https:\/\/[^/]+\/functions\/v1\/[^/]+/, '');
      const c = { path, method: opts.method || 'GET', headers: opts.headers };
      calls.push(c);
      const now = () => (path.startsWith('/today') ? (server ? bundle(path) : null) : answer(path));
      if (!hold(path, c)) {
        if (path.startsWith('/today') && !server) return Promise.resolve(reply(404, { error: 'not found' }));
        return Promise.resolve(reply(200, now()));
      }
      return new Promise((res, rej) => {
        c.ok = (body = now()) => res(reply(200, body));
        c.fail = (status = 500) => res(reply(status, { error: 'boom' }));
        c.drop = () => rej(new Error('network'));
      });
    },
  });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  const gets = p => calls.filter(c => c.method === 'GET' && c.path.replace(/\?.*/, '') === p);
  const held = p => calls.filter(c => c.ok && c.path.replace(/\?.*/, '') === p);
  return { run, el, calls, ls, timers, D, gets, held, bundle, answer };
}

// ---------- Josh's two pd_today regressions (17 Dec, reproduced on 5340b1b)
test('saved Today: two bundles answering B then A keep B (an older reply never overwrites a newer one)', async () => {
  const a = harness({ hold: p => p.startsWith('/today') });
  await tick();
  a.held('/today')[0].ok(); await tick();
  a.run('var rr=todayRange()');
  const A = a.run('todayFetch(rr,["/retail-lines"])'), B = a.run('todayFetch(rr,["/retail-lines"])');
  const [ca, cb] = a.held('/today').slice(-2);
  const withNote = (txt, path) => { const b = a.bundle(path); b.parts['/notes'].body = { ...b.parts['/notes'].body, open: [{ id: 9, kind: 'heads_up', body: txt, department: 'Grocer', created_by: 'Fern', created_at: '2026-12-06T00:00:00Z' }] }; return b; };
  cb.ok(withNote('from B', cb.path)); await B;
  ca.ok(withNote('from A', ca.path)); await A;
  assert.equal(JSON.parse(a.ls.pd_today).parts['/notes'].body.open[0].body, 'from B');
});

test('saved Today: a save finishing while a bundle is on its way stops that older reply repopulating pd_today', async () => {
  const a = harness({ hold: p => p.startsWith('/today') });
  await tick();
  a.held('/today')[0].ok(); await tick();
  assert.ok(a.ls.pd_today, 'saved after the first load');
  const pending = a.run('todayFetch(todayRange(),["/retail-lines"])');
  const old = a.held('/today').at(-1);
  await a.run('api("/notes",{method:"POST",body:"{}"})');
  assert.equal(a.ls.pd_today, undefined, 'the save drops the saved copy');
  old.ok(); await pending; await tick();
  assert.equal(a.ls.pd_today, undefined, 'the pre-save reply is not saved');
});

test('saved Today: retail joins the saved copy only from the same generation', async () => {
  const a = harness({ hold: p => p === '/retail-lines' });
  await tick();
  const r = a.held('/retail-lines')[0];
  assert.ok(a.ls.pd_today && !JSON.parse(a.ls.pd_today).parts['/retail-lines'], 'bundle saved without retail');
  r.ok(); await tick();
  assert.equal(JSON.parse(a.ls.pd_today).parts['/retail-lines'].body.cards[0].supplier, 'Gift Co');
  // a write between the start and the answer: the retail answer is not saved
  a.run('READS=new Map();loadRetail()');
  const r2 = a.held('/retail-lines').at(-1);
  await a.run('api("/notes",{method:"POST",body:"{}"})');
  r2.ok(); await tick();
  assert.equal(a.ls.pd_today, undefined);
});

// ---------- Today does not wait on retail
test('Today: notes, the bar and labels draw while retail is still on its way; a retail failure shows Try again and retries', async () => {
  const a = harness({ hold: p => p === '/retail-lines' });
  await tick();
  assert.equal(a.gets('/today').length, 1);
  assert.match(a.gets('/today')[0].path, /skip=\/retail-lines/);
  assert.match(a.el('notes').innerHTML, /Till 2 sticky/, 'notes drawn before retail answers');
  assert.match(a.el('dlv-bar').innerHTML, /1 job on 1 delivery to finish/, 'bar drawn from deliveries alone');
  // retail can only outrank a delivery job through a retail Resume, and none is saved on this device today
  assert.match(a.el('shift-next').innerHTML, /Start next delivery · Veg Co/, 'next job shown without waiting for retail');
  a.held('/retail-lines')[0].fail(500); await tick();
  assert.match(a.el('retail-warning').innerHTML, /Couldn.*?t load retail matches[\s\S]*loadRetail\(\)/);
  assert.doesNotMatch(a.el('shift-next').innerHTML, /Finding/, 'a failed read settles');
  assert.match(a.el('shift-next').innerHTML, /Start next delivery · Veg Co/);
  const n = a.gets('/retail-lines').length;
  const again = a.run('loadRetail()'); await tick();
  assert.equal(a.gets('/retail-lines').length, n + 1, 'Try again reads again (a failure is never reused)');
  a.held('/retail-lines').at(-1).ok(); await again; await tick();
  assert.equal(a.el('retail-warning').innerHTML, '');
  assert.match(a.el('dlv-bar').innerHTML, /3 jobs on 2 deliveries to finish/, 'retry adds the retail matches');
});

test('Today: a slow or failing bundle never blocks retail, and each part retries on its own', async () => {
  const a = harness({ hold: p => p.startsWith('/today') });
  await tick();
  assert.equal(a.gets('/retail-lines').length, 1, 'retail read beside the bundle');
  a.held('/today')[0].fail(500); await tick();
  for (const p of ['/notes', '/deliveries', '/shift']) assert.equal(a.gets(p).length, 1, p + ' read on its own after the bundle failed');
  assert.match(a.el('notes').innerHTML, /Till 2 sticky/);
  assert.equal(a.gets('/retail-lines').length, 1, 'retail not read twice');
});

test('Today: an older server (v51) that ignores skip still gives a correct Today; retail is read once beside it', async () => {
  const a = harness({ server: 'v51' });
  await tick();
  assert.equal(a.gets('/today').length, 1);
  assert.equal(a.gets('/retail-lines').length, 1);
  assert.match(a.el('dlv-bar').innerHTML, /3 jobs on 2 deliveries to finish/);
  assert.ok(!JSON.parse(a.ls.pd_today).parts['/retail-lines'] || JSON.parse(a.ls.pd_today).gen === a.run('READ_GEN'));
});

test('Today: a server without /today falls back to the five separate reads', async () => {
  const a = harness({ server: null });
  await tick();
  for (const p of ['/notes', '/deliveries', '/retail-lines', '/shift', '/calendar']) assert.equal(a.gets(p).length, 1, p);
  assert.match(a.el('dlv-bar').innerHTML, /3 jobs on 2 deliveries to finish/);
});

// ---------- next job priority while reads land at different times
const carriedCard = { source_id: 'o1', supplier: 'Old Co', invoice_date: '2026-12-01', tasks: [{ id: 5, kind: 'count', status: 'open', age_days: 3, info: {} }] };
test('next job: held while deliveries are loading, even if retail answers first; then the carried-over job wins', async () => {
  const a = harness({ hold: p => p.startsWith('/today'), data: { deliveries: { owner: false, staff: [], cards: [carriedCard] } } });
  await tick();
  assert.match(a.el('shift-next').innerHTML, /Finding your next job/, 'retail known, deliveries not: no Match products job yet');
  assert.doesNotMatch(a.el('shift-next').innerHTML, /Match products/);
  a.run('startShiftJob()');   // tapping during the wait does nothing
  a.held('/today')[0].ok(); await tick();
  assert.match(a.el('shift-next').innerHTML, /Carried over · Old Co/);
});

test('next job: waits for retail when retail work was saved on this device today (a retail Resume may outrank deliveries)', async () => {
  const a = harness({ hold: p => p === '/retail-lines' });
  a.run('rememberWork("retail","r1")');
  await a.run('VIEW++;READS=new Map();todayLoad()'); await tick();
  assert.match(a.el('shift-next').innerHTML, /Finding your next job/);
  a.run('startShiftJob()');
  for (const c of a.held('/retail-lines')) c.ok();
  await tick();
  assert.match(a.el('shift-next').innerHTML, /Resume · Gift Co/);
});

test('next job: with no delivery job, a retail match waits for retail and is never shown from a half-known state', async () => {
  const a = harness({ hold: p => p === '/retail-lines', data: { deliveries: { owner: false, staff: [], cards: [] } } });
  await tick();
  assert.match(a.el('shift-next').innerHTML, /Finding your next job/);
  for (const c of a.held('/retail-lines')) c.ok();
  await tick();
  assert.match(a.el('shift-next').innerHTML, /Match products · Gift Co/);
});

test('next job: a use-by check due today shows as soon as the notes are in', async () => {
  const notes = { owner: false, staff: [], today: melToday(), open: [{ id: 21, kind: 'use_soon', item: 'Loaf', use_by: melToday(), department: 'Grocer', created_by: 'Fern', created_at: '2026-12-06T00:00:00Z' }], done_today: [] };
  const a = harness({ hold: p => p === '/retail-lines', data: { notes } });
  await tick();
  assert.match(a.el('shift-next').innerHTML, /Loaf/, 'due date outranks everything, so no need to wait for retail');
});

test('next job: resume keeps priority when retail arrives late', async () => {
  const a = harness({ hold: p => p === '/retail-lines', store: {} });
  a.run('resumeCandidate=(kind,cards)=>kind==="delivery"&&cards[0]?{kind,id:cards[0].source_id,supplier:cards[0].supplier}:null');
  await a.run('VIEW++;todayLoad()'); await tick();
  assert.match(a.el('shift-next').innerHTML, /Resume · Veg Co/, 'a delivery resume is final without retail');
  for (const c of a.held('/retail-lines')) c.ok();
  await tick();
  assert.match(a.el('shift-next').innerHTML, /Resume/);
  assert.doesNotMatch(a.el('shift-next').innerHTML, /Match products/);
});

test('next job: all three reads failing still settles (no endless "Finding"), and no job is invented', async () => {
  const a = harness({ hold: p => p.startsWith('/today') || p === '/retail-lines' || p === '/notes' || p === '/deliveries' || p === '/shift' || p.startsWith('/calendar') });
  await tick();
  for (const c of a.held('/today')) c.fail(500);
  await tick();
  for (const p of ['/retail-lines', '/notes', '/deliveries', '/shift', '/calendar']) for (const c of a.held(p)) c.fail(500);
  await tick();
  assert.match(a.el('shift-next').innerHTML, /Couldn.*?t check use-by dates, so no next job yet/);
  assert.doesNotMatch(a.el('shift-next').innerHTML, /<button/);
  assert.doesNotMatch(a.el('dlv-bar').innerHTML, /jobs? on/, 'no false all-clear: the bar shows the error');
  assert.match(a.el('dlv-bar').innerHTML, /Couldn.*?t load deliveries to finish/);
});

// ---------- shared reads: Deliveries / Back reuse, write invalidation, roles, Refresh
test('Today -> Deliveries reuses the retail and deliveries reads; Back to Today reuses them too', async () => {
  const a = harness();
  await tick();
  const before = { d: a.gets('/deliveries').length, r: a.gets('/retail-lines').length };
  await a.run('goTab("deliveries")'); await tick();
  assert.equal(a.gets('/deliveries').length, before.d, 'the bundle answer on Today is reused by Deliveries');
  assert.equal(a.gets('/retail-lines').length, before.r, 'retail reused from Today');
  await a.run('goTab("today")'); await tick();
  assert.match(a.gets('/today').at(-1).path, /skip=\/retail-lines,\/deliveries/, 'back on Today the bundle skips the fresh deliveries read');
  assert.equal(a.gets('/deliveries').length, before.d);
  await a.run('goTab("deliveries")'); await tick();
  assert.equal(a.gets('/deliveries').length, before.d, 'second switch reads nothing again');
  assert.equal(a.gets('/retail-lines').length, before.r);
  assert.match(a.el('finish').innerHTML, /Veg Co[\s\S]*|Gift Co/);
});

test('shared reads: a read on its way is shared, and a write while it is on its way means it is neither kept nor handed back', async () => {
  const a = harness({ hold: p => p === '/deliveries' });
  await tick();
  for (const c of a.held('/deliveries')) c.ok();
  await tick();
  a.run('READS=new Map()');
  const n = a.gets('/deliveries').length;
  const p1 = a.run('readShared("/deliveries")'), p2 = a.run('readShared("/deliveries")');
  assert.equal(a.gets('/deliveries').length, n + 1, 'second caller shares the read on its way');
  await a.run('api("/tasks/1/done",{method:"POST",body:"{}"})');
  a.D.deliveries = { owner: false, staff: [], cards: [] };   // the server after the write
  a.held('/deliveries').at(-2 + 1).ok({ owner: false, staff: [], cards: [carriedCard] });   // the pre-write answer
  await tick();
  assert.equal(a.gets('/deliveries').length, n + 2, 'callers read again after the write');
  a.held('/deliveries').at(-1).ok(); await tick();
  const [r1, r2] = await Promise.all([p1, p2]);
  assert.equal(r1.body.cards.length, 0, 'never the pre-write answer');
  assert.equal(r2.body.cards.length, 0);
  r1.body.cards.push('x');
  assert.equal(r2.body.cards.length, 0, 'each caller gets its own copy');
});

test('shared reads: owner and staff keys never share an entry; a failure is never kept; Refresh reads again', async () => {
  const a = harness({ owner: true });
  await tick();
  a.run('READS=new Map()');
  await a.run('readShared("/retail-lines")');
  const n = a.gets('/retail-lines').length;
  await a.run('readShared("/retail-lines")');
  assert.equal(a.gets('/retail-lines').length, n, 'same role reuses');
  a.run('OWNER=null');
  await a.run('readShared("/retail-lines")');
  assert.equal(a.gets('/retail-lines').length, n + 1, 'staff role reads its own');
  assert.ok(!a.gets('/retail-lines').at(-1).headers['x-owner-key']);
  // failure not kept
  const b = harness({ hold: p => p === '/notes' });
  await tick();
  b.run('READS=new Map()');
  const f = b.run('readShared("/notes")'); b.held('/notes').at(-1).fail(500); await f;
  const m = b.gets('/notes').length;
  const g = b.run('readShared("/notes")');
  assert.equal(b.gets('/notes').length, m + 1, 'failed answer not reused');
  b.held('/notes').at(-1).ok(); await g;
  // Refresh
  const c = harness();
  await tick();
  await c.run('goTab("deliveries")'); await tick();
  const d = c.gets('/deliveries').length, r = c.gets('/retail-lines').length;
  await c.run('freshView()'); await tick();
  assert.equal(c.gets('/deliveries').length, d + 1);
  assert.equal(c.gets('/retail-lines').length, r + 1);
});

test('shared reads expire after 20 seconds', async () => {
  const a = harness();
  await tick();
  await a.run('goTab("deliveries")'); await tick();
  const n = a.gets('/retail-lines').length;
  a.run('for (const e of READS.values()) e.at -= 21000');
  await a.run('goTab("today")'); await tick();
  await a.run('goTab("deliveries")'); await tick();
  assert.ok(a.gets('/retail-lines').length > n);
});

test('out-of-order: leaving Today before the bundle answers draws nothing stale on the next screen', async () => {
  const a = harness({ hold: p => p.startsWith('/today') });
  await tick();
  await a.run('goTab("find")'); await tick();
  a.held('/today')[0].ok(); await tick();
  assert.equal(a.run('TAB'), 'find');
  assert.equal(a.el('dlv-bar').innerHTML, '', 'no Today bar drawn after leaving');
});

test('out-of-order: a write on Today while the bundle is on its way reads its parts again (no pre-write notes)', async () => {
  const a = harness({ hold: p => p.startsWith('/today') });
  await tick();
  a.D.notes = { ...a.D.notes, open: [] };   // the note is ticked off below
  await a.run('api("/notes/7/done",{method:"POST",body:"{}"})');
  a.held('/today')[0].ok(a.bundle(a.held('/today')[0].path)); await tick();
  // bundle carried the old note list, but it predates the write, so /notes was read again
  const old = a.bundle('/today?from=x&to=y').parts['/notes'];
  assert.ok(a.gets('/notes').length >= 1, 'notes read again after the write');
  assert.doesNotMatch(a.el('notes').innerHTML, /Till 2 sticky/);
  void old;
});

test('drafts: a count draft typed before a tab switch is still there after Today and Deliveries reload', async () => {
  const a = harness();
  await tick();
  a.run('COUNT_DRAFT[1]="4";countDraftKeep()');
  await a.run('goTab("deliveries")'); await tick();
  await a.run('goTab("today")'); await tick();
  await a.run('freshView()'); await tick();
  assert.equal(a.run('COUNT_DRAFT[1]'), '4', 'task 1 is still open, so its draft stays');
});

// ---------- 18 Dec 2026: follow-up after the ChatGPT review of #99 (missed use-by, stale deliveries, hidden price
// decisions, retries that don't read again)
test('use-by: when the notes fail, no delivery or retail job is offered over a use-by check that may be due', async () => {
  const a = harness({ hold: p => p.startsWith('/today') || p === '/notes' });
  await tick();
  const c = a.held('/today')[0], b = a.bundle(c.path);
  b.parts['/notes'] = { status: 500, body: { error: 'boom' } };
  c.ok(b); await tick();
  // the part failed in the bundle, so /notes is read on its own: fail that too
  for (const n of a.calls.filter(x => x.path === '/notes' && x.ok)) n.fail(500);
  await tick();
  assert.doesNotMatch(a.el('shift-next').innerHTML, /Start next delivery|Match products|Carried over/);
  assert.match(a.el('shift-next').innerHTML, /use-by/i);
  // Try again on the notes works: the hold lifts and the delivery job shows
  a.run('freshReads();loadNotes()'); await tick();
  a.calls.filter(x => x.path === '/notes' && x.ok).at(-1).ok(); await tick();
  assert.match(a.el('shift-next').innerHTML, /Start next delivery · Veg Co/);
});

test('deliveries: Try again and a delivery Refresh always read again, even with a recent shared read', async () => {
  const a = harness();
  await tick();
  await a.run('goTab("deliveries")'); await tick();
  const n = a.gets('/deliveries').length;
  await a.run('refreshDelivery()'); await tick();
  assert.equal(a.gets('/deliveries').length, n + 1, 'Refresh on a delivery reads again');
  await a.run('goTab("deliveries")'); await tick();
  const m = a.gets('/deliveries').length, r2 = a.gets('/retail-lines').length;
  await a.run('loadDeliveries()'); await tick();
  assert.equal(a.gets('/deliveries').length, m, 'plain reload reuses the shared read');
  await a.run('freshReads();loadDeliveries()'); await tick();
  assert.equal(a.gets('/deliveries').length, m + 1, 'Try again reads again');
  await a.run('freshReads();loadRetail()'); await tick();
  assert.equal(a.gets('/retail-lines').length, r2 + 1);
  assert.match(a.run('loadErr({}, "x", "loadDeliveries()")'), /onclick="freshReads\(\);loadDeliveries\(\)"/);
});

test('price decisions: a reused deliveries read keeps its own age, so Price decisions never trusts one over 20 s old', async () => {
  const a = harness({ owner: true });
  await tick();
  await a.run('goTab("josh")'); await tick();
  const age = ms => a.run(`for (const e of READS.values()) if (e.at) e.at -= ${ms}; DLV_AT -= ${ms}`);
  age(15000);
  await a.run('goTab("today")'); await tick();
  await a.run('goTab("josh")'); await tick();   // reuses the 15 s old read
  const n = a.gets('/deliveries').length;
  assert.ok(Date.now() - a.run('DLV_AT') >= 15000, 'reuse does not reset the read time (the old code set it to now)');
  age(10000);
  await a.run('joshScreen()'); await tick();
  assert.equal(a.gets('/deliveries').length, n + 1, '25 s old: read again');
});
