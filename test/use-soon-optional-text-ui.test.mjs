// Use soon text optional (v32, 5 Dec 2026), page side. Josh: "it won't let me proceed without entering something into
// the notes section, which there may not need anything if the item and date are entered". Synthetic data; fake DOM,
// fetch and clock (same harness as notes-ui.test.mjs).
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

test('Use soon: the note text says optional and an item + use-by save with no text', async () => {
  const a = notesPage(() => [200, { ok: true, note: OPEN[0] }]);
  await a.run('homeScreen()'); await flush();
  a.run('noteForm()'); a.run("noteKind('use_soon')");
  assert.match(a.app(), />Note \(optional\)<textarea/);
  a.el('nf-q').value = 'milk'; await a.run('noteSearch()'); await flush(); a.run('noteItem(0)');
  a.run("noteUseBy('2026-12-06')"); a.el('nf-useby').value = '2026-12-06';
  a.el('nf-body').value = '';
  await a.run('noteSave(0)'); await flush();
  const p = a.posts()[0];
  assert.equal(p.body.body, '');
  assert.equal(p.body.stock_item_id, 77);
  assert.equal(p.body.use_by, '2026-12-06');
  assert.match(a.el('notes').innerHTML, /Note added/);
});

test('Use soon with no text still needs the use-by date and the item; spaces count as no text', async () => {
  const a = notesPage(() => [200, { ok: true, note: OPEN[0] }]);
  await a.run('homeScreen()'); await flush();
  a.run('noteForm()'); a.run("noteKind('use_soon')");
  a.el('nf-body').value = '  ​';
  a.el('nf-useby').value = ''; a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /Pick the use-by date/);
  a.el('nf-useby').value = '2026-12-06'; a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /Pick the item/);
  assert.equal(a.posts().length, 0);
  a.el('nf-q').value = 'Lemon curd'; a.run('noteItem(-1)');
  await a.run('noteSave(0)'); await flush();
  assert.equal(a.posts()[0].body.body, '');
  assert.equal(a.posts()[0].body.item_text, 'Lemon curd');
});

test('Heads-up and Unfinished job: text still required and labelled plainly', async () => {
  for (const kind of ['heads_up', 'unfinished']) {
    const a = notesPage();
    await a.run('homeScreen()'); await flush();
    a.run('noteForm()'); a.run(`noteKind('${kind}')`);
    assert.match(a.app(), />Note<textarea/);
    a.el('nf-body').value = ''; a.run('noteSave(0)');
    assert.match(a.el('nf-msg').innerHTML, /Type the note first/);
    assert.equal(a.posts().length, 0);
  }
});

test('Today, Done and photo screens: a Use soon note with no text shows its item as the main line', async () => {
  const bare = N({ id: 9, kind: 'use_soon', body: '', item: 'Ricotta 1kg', qty: 2, use_by: '2026-12-06', has_photo: true, photo_url: 'https://signed.example/x.jpg' });
  const a = notesPage(undefined, { list: { open: [bare], done_today: [] } });
  await a.run('homeScreen()'); await flush();
  const h = a.el('notes').innerHTML;
  assert.match(h, /<div class="nbody">Ricotta 1kg<\/div><div class="muted">qty 2 · <b>use by/);
  assert.doesNotMatch(h, /<div class="nbody"><\/div>/);
  a.run("noteAct(9, 'done')");
  assert.match(a.app(), /Tick off this note<\/h2><p class="q">Ricotta 1kg<\/p>/);
  a.run('notePhoto(9)');
  assert.match(a.app(), /<p class="q">Ricotta 1kg<\/p><img/);
  const withText = notesPage(undefined, { list: { open: [{ ...bare, body: 'Top shelf' }], done_today: [] } });
  await withText.run('homeScreen()'); await flush();
  assert.match(withText.el('notes').innerHTML, /<div class="nbody">Top shelf<\/div><div class="muted">Ricotta 1kg · qty 2/);
});
