// Use soon item rule (v31, 5 Dec 2026), page side: a Use soon note needs a picked item or Not listed? words. Synthetic
// data; fake DOM, fetch and clock (same harness as notes-ui.test.mjs).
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

const fresh = async (onPost) => { const a = notesPage(onPost); await a.run('homeScreen()'); await flush(); a.run('noteForm()'); a.run("noteKind('use_soon')");
  a.el('nf-body').value = 'Open tub'; a.el('nf-useby').value = '2026-12-06'; return a; };

test('Use soon form: Item is required and says how to pick it or use Not listed?', async () => {
  const a = await fresh();
  assert.match(a.app(), /<h3 style="margin-top:16px">Item<\/h3><p class="muted"[^>]*>Search and tap the item\. Not in the list\? Type it and tap <b>Not listed\?<\/b>/);
  assert.doesNotMatch(a.app(), /Item \(optional\)/);
});

test('no item: refused on the iPad; typed-but-not-picked words are named back; nothing sent', async () => {
  const a = await fresh();
  a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /Pick the item: search and tap it, or type it and tap <b>Not listed\?/);
  a.el('nf-q').value = 'ricotta'; await a.run('noteSearch()'); await flush();
  a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /Tap the item in the list, or tap <b>Not listed\?<\/b> to use “ricotta”/);
  assert.equal(a.posts().length, 0);
});

test('Not listed?: blank or invisible words refused; uses the words in the box now, not the ones last searched', async () => {
  const a = await fresh();
  a.el('nf-q').value = '  ​'; a.run('noteItem(-1)');
  assert.match(a.app(), /id="nf-msg" role="status"><span class="note err"[^>]*>Type the item in the search box first/);
  assert.equal(a.run('NOTEF.itemText'), '');
  a.el('nf-q').value = 'lem'; await a.run('noteSearch()'); await flush();
  a.el('nf-q').value = '  Lemon curd  '; a.run("noteQ('  Lemon curd  ')");
  assert.equal(a.el('nf-nl').textContent, 'Lemon curd', 'label follows typing before the next search');
  a.run('noteItem(-1)');
  assert.equal(a.run('NOTEF.itemText'), 'Lemon curd');
  assert.match(a.app(), /<span class="pill staff">Lemon curd<\/span><span class="muted">as typed/);
});

test('search results hide Not listed? while the box is blank; a failed search still offers Not listed?', async () => {
  const a = await fresh();
  a.run("NOTEF.q = '   '; NOTEF.results = []"); a.run('drawNoteResults()');
  assert.doesNotMatch(a.el('nf-res').innerHTML, /Not listed\?/);
  const c = page(async (p) => p.startsWith('/order-items/search') ? [500, { error: 'x' }] : p === '/notes' ? [200, LIST] : DEFAULT);
  await c.run('homeScreen()'); await flush(); c.run('noteForm()'); c.run("noteKind('use_soon')");
  c.el('nf-q').value = 'Basil'; await c.run('noteSearch()'); await flush();
  assert.match(c.el('nf-res').innerHTML, /Search isn't working right now\. Type the item and tap <b>Not listed\?/);
  assert.match(c.el('nf-res').innerHTML, /noteItem\(-1\)"><b>Not listed\?<\/b>[\s\S]*Basil/);
  c.run('noteItem(-1)');
  assert.equal(c.run('NOTEF.itemText'), 'Basil');
});

test('Change clears the pick, so the note cannot be saved until an item is picked again', async () => {
  const a = await fresh();
  a.el('nf-q').value = 'milk'; await a.run('noteSearch()'); await flush();
  a.run('noteItem(0)'); a.run('noteItem(null)');
  a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /Pick the item|Tap the item in the list/);
  assert.equal(a.posts().length, 0);
});

test('stale pick (server item_stale): pick cleared, search box refilled, new op_id after re-picking', async () => {
  let n = 0;
  const a = await fresh(() => { n++; return n === 1 ? [400, { ok: false, code: 'item_stale', error: 'That item is no longer in the list. Search again, or tap Not listed? to type it.' }]
    : [200, { ok: true, note: OPEN[0] }]; });
  a.el('nf-q').value = 'milk'; await a.run('noteSearch()'); await flush();
  a.run('noteItem(0)');
  await a.run('noteSave(0)'); await flush();
  assert.match(a.app(), /id="nf-msg" role="status"><span class="note err"[^>]*>That item is no longer in the list/);
  assert.equal(a.run('NOTEF.item'), null);
  assert.match(a.app(), /id="nf-q"[^>]*value="Milk Test 2L"/);
  assert.equal(a.el('nf-body').value, 'Open tub', 'the note text is kept');
  a.el('nf-q').value = 'Milk Test 2L'; a.run('noteItem(-1)');
  await a.run('noteSave(0)'); await flush();
  const [p1, p2] = a.posts();
  assert.equal(p1.body.stock_item_id, 77);
  assert.equal(p2.body.item_text, 'Milk Test 2L');
  assert.ok(!('stock_item_id' in p2.body));
  assert.notEqual(p1.body.op_id, p2.body.op_id, 'a different item gets a new op_id');
  assert.match(a.el('notes').innerHTML, /Note added/);
});

test('server item_required is shown and the form kept; Heads-up and Unfinished still save with no item', async () => {
  const a = await fresh(() => [400, { ok: false, code: 'item_required', error: 'Pick the item: search and tap it, or tap Not listed? to use the words you typed.' }]);
  a.run("NOTEF.itemText = 'Jam'"); a.run('drawNoteForm()');
  await a.run('noteSave(0)'); await flush();
  assert.match(a.el('nf-msg').innerHTML, /Pick the item: search and tap it/);
  assert.match(a.app(), /Add a note for the next shift/);
  for (const kind of ['heads_up', 'unfinished']) {
    const b = notesPage(() => [200, { ok: true, note: OPEN[4] }]);
    await b.run('homeScreen()'); await flush();
    b.run('noteForm()'); b.run("noteKind('use_soon')");
    b.el('nf-q').value = 'milk'; await b.run('noteSearch()'); await flush(); b.run('noteItem(0)');
    b.run(`noteKind('${kind}')`); b.el('nf-body').value = 'Courier Monday';
    await b.run('noteSave(0)'); await flush();
    assert.deepEqual(Object.keys(b.posts()[0].body).sort(), ['body', 'by', 'department', 'kind', 'op_id'], kind);
  }
});

test('note text of invisible characters is blank (Heads-up; Use soon text is optional since v32)', async () => {
  const a = await fresh();
  a.run("noteKind('heads_up')");
  a.el('nf-body').value = '​ '; a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /Type the note first/);
  assert.equal(a.posts().length, 0);
});
