// Regression (5 Dec 2026, found live): Add a note tapped before Today's /notes reply showed "Tap your name to save" with
// no names, for good. Synthetic data; fake DOM, fetch and clock (same harness as notes-ui.test.mjs).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const SAT = '2026-12-05T03:50:00Z';
const flush = async () => { for (let i = 0; i < 6; i++) await new Promise(r => setImmediate(r)); };
const IN_PILOT = '2026-12-06T00:00:00Z', AFTER = '2026-12-19T02:00:00Z';

function page(routes, { owner = false, now = SAT } = {}) {
  const elements = new Map(), calls = [], clip = [];
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, disabled: false, dataset: {} }); return elements.get(id); };
  const T = new Date(now).getTime();
  class FakeDate extends Date { constructor(...a) { super(...(a.length ? a : [T])); } static now() { return T; } }
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : owner && k === 'pd_owner' ? 'e'.repeat(48) : null), setItem() {} },
    window: { scrollTo() {} }, navigator: { clipboard: { writeText: async t => { clip.push(t); } } },
    document: { getElementById: el, querySelector: () => null, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date: FakeDate, Math, JSON, Promise,
    crypto: { randomUUID: () => 'op-' + Math.random().toString(36).slice(2) },
    fetch: async (url, opts = {}) => {
      const path = url.replace(/^https:\/\/[^/]+\/functions\/v1\/[^/]+/, ''), body = opts.body ? JSON.parse(opts.body) : null;
      calls.push({ path, method: opts.method || 'GET', body });
      const r = await routes(path, body, calls);
      if (r === 'offline') throw new TypeError('Failed to fetch');
      return { ok: r[0] >= 200 && r[0] < 300, status: r[0], json: async () => r[1] };
    },
  });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  return { run, el, calls, clip, app: () => el('app').innerHTML, posts: () => calls.filter(c => c.method === 'POST') };
}
const DEFAULT = [200, { owner: false, items: [], cards: [], recent: [], months: [], staff: [] }];
const N = (o) => ({ department: null, use_by: null, item: null, qty: null, has_photo: false, photo_url: null, created_by: 'Fern',
  created_at: '2026-12-05T03:40:00Z', pinned: false, done_by: null, done_at: null, urgent: false, state: 'open', ...o });
const OPEN = [
  N({ id: 1, kind: 'use_soon', department: 'Cafe', body: 'Open ricotta <tub>', use_by: '2026-12-05', item: 'Ricotta 1kg', qty: 1, urgent: true,
      has_photo: true, photo_url: 'https://signed.example/notes/a.jpg?token=t' }),
  N({ id: 2, kind: 'use_soon', body: 'Berries', use_by: '2026-12-06' }),
  N({ id: 3, kind: 'unfinished', department: 'Garden', body: 'Half the pots repriced', created_by: 'Rach' }),
  N({ id: 4, kind: 'heads_up', body: 'Courier Monday', pinned: true }),
  N({ id: 5, kind: 'heads_up', body: 'Till 2 sticky' }),
];
const DONE = [N({ id: 6, kind: 'unfinished', body: 'Bins out', done_by: 'Rach', done_at: '2026-12-05T04:10:00Z', state: 'done_today' })];
const LIST = { owner: false, staff: ['Fern', 'Rach'], today: '2026-12-05', open: OPEN, done_today: DONE };
function notesPage(onPost = () => [500, {}], opt = {}) {
  return page(async (p, b, calls) => {
    if (p === '/notes' && !b) return [200, { ...LIST, owner: !!opt.owner, ...(opt.list || {}) }];
    if (p === '/notes/history') return opt.history || [403, { error: 'owner only' }];
    if (p.startsWith('/order-items/search')) return [200, [{ stock_item_id: 77, name: 'Milk Test 2L', department: 'Cafe' }]];
    if (p.startsWith('/notes')) return onPost(p, b, calls);
    if (p === '/deliveries') return [200, { owner: !!opt.owner, staff: ['Fern', 'Rach'], cards: [] }];
    return DEFAULT;
  }, opt);
}

// a /notes reply the test releases by hand
function gate() { let open; const p = new Promise(r => { open = r; }); return { p, open }; }
function racePage(replies) {
  const notesCalls = [];
  const a = page(async (p, b) => {
    if (p === '/notes' && !b) { notesCalls.push(p); const g = replies.shift(); return g ? (g.p ? await g.p : g) : [200, LIST]; }
    if (p === '/notes' && b) return [200, { ok: true, note: OPEN[4] }];
    if (p === '/deliveries') return [200, { owner: false, staff: [], cards: [] }];   // no names from elsewhere either
    return DEFAULT;
  });
  return { ...a, notesCalls };
}

test('race (5 Dec): Add a note before Today\'s /notes answers shows Loading names, then the names, keeping what was typed', async () => {
  const g = gate();
  const a = racePage([g]);   // the page's own start-up load of Today asks /notes; it hasn't answered
  await flush();
  const before = a.notesCalls.length;
  a.run('noteForm()'); a.run("noteKind('heads_up')");
  a.el('nf-body').value = 'Courier Monday';
  assert.match(a.app(), /Tap your name to save<\/h3><p class="muted" id="nf-names">Loading names…/);
  assert.doesNotMatch(a.app(), /<div class="grid"><\/div>/, 'never an empty name grid');
  assert.equal(a.notesCalls.length, before, 'the form shares Today\'s pending /notes read');
  g.open([200, LIST]); await flush();
  assert.match(a.app(), /noteSave\(0\)">Fern[\s\S]*noteSave\(1\)">Rach/);
  assert.equal(a.run('NOTEF.body'), 'Courier Monday');
  assert.match(a.app(), />Courier Monday<\/textarea>/);
  await a.run('noteSave(0)'); await flush();
  assert.equal(a.posts()[0].body.by, 'Fern');
  assert.equal(a.posts()[0].body.body, 'Courier Monday');
});

test('race: Today\'s /notes fails before the form opens; the form asks again, failure shows Try again, inputs kept', async () => {
  const a = racePage([[500, { error: 'x' }], [500, { error: 'x' }], [200, LIST]]);
  await flush();
  assert.match(a.el('notes').innerHTML, /Couldn&#39;t load the notes/);
  a.run('noteForm()'); a.run("noteKind('unfinished')");
  a.el('nf-body').value = 'Back row of pots'; await flush();
  assert.match(a.app(), /id="nf-names">Couldn't load the staff names\. What you've typed is kept\. <button class="secondary small" onclick="noteNamesLoad\(\)">Try again/);
  assert.equal(a.run('NOTEF.body'), 'Back row of pots');
  await a.run('noteNamesLoad()'); await flush();
  assert.match(a.app(), /noteSave\(0\)">Fern/);
  assert.match(a.app(), />Back row of pots<\/textarea>/);
  assert.ok(a.notesCalls.length >= 3);
});

test('race: a names reply after the form was cancelled does not draw the form again', async () => {
  const g = gate();
  const a = racePage([[500, { error: 'x' }], g]);
  await flush();
  a.run('noteForm()'); await flush();
  a.run('homeScreen()');   // Cancel: Today asks /notes again and shares the same pending read
  g.open([200, LIST]); await flush();
  assert.doesNotMatch(a.app(), /Add a note for the next shift/);
  assert.match(a.el('notes').innerHTML, /Courier Monday/);
});

test('names already loaded: the form shows them at once and asks nothing more', async () => {
  const a = racePage([]);
  await flush();
  const before = a.notesCalls.length;
  a.run('noteForm()'); await flush();
  assert.match(a.app(), /noteSave\(0\)">Fern/);
  assert.equal(a.notesCalls.length, before);
});
