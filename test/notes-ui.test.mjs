// Notes for next shift (v29): Today section, add form, Done / Pin, owner-only history. Synthetic data; fake DOM, fetch
// and clock (Sat 5 Dec 2026 2:50pm Melbourne unless a test says otherwise).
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

test('Today: "Notes for next shift" sits at the top of Today, in server order, with type, department, item, use-by, photo and who/when', async () => {
  const a = notesPage();
  await a.run('homeScreen()'); await flush();
  const h = a.app();
  assert.match(h, /Notes for next shift<\/h2><div class="row" style="margin:0;gap:8px"><button class="primary small" onclick="noteForm\(\)">Add a note<\/button><button class="secondary small" onclick="noteForm\(\{ kind: 'use_soon' \}\)">Add use-by date/);
  assert.ok(h.indexOf('Notes for next shift') < h.indexOf('id="dlv"'), 'notes come before Deliveries to finish');
  const n = a.el('notes').innerHTML;
  const order = ['Open ricotta', 'Berries', 'Half the pots', 'Courier Monday', 'Till 2 sticky'].map(t => n.indexOf(t));
  assert.deepEqual([...order].sort((x, y) => x - y), order, 'kept in the server order');
  assert.match(n, /class="card nnote urgent" id="note1">/);
  assert.match(n, /<span class="pill bad">Use-by date<\/span><span class="pill">Café<\/span>/);
  assert.match(n, /Open ricotta &lt;tub&gt;/, 'text escaped');
  assert.match(n, /Ricotta 1kg · qty 1 · <b class="red">use by today<\/b>/);
  assert.match(n, /<span class="pill warn">Use-by date<\/span>[\s\S]*Berries[\s\S]*use by tomorrow/);
  assert.match(n, /<img class="nthumb" src="https:\/\/signed\.example\/notes\/a\.jpg\?token=t"/);
  assert.match(n, /Fern, Sat 2:40pm/);
  assert.match(n, /Unfinished job<\/span><span class="pill">Garden<\/span>[\s\S]*Rach, Sat 2:40pm/);
  assert.match(n, /Courier Monday[\s\S]*noteAct\(4,'unpin'\)">Unpin/);
  assert.match(n, /Till 2 sticky[\s\S]*noteAct\(5,'pin'\)">Pin/);
  assert.equal((n.match(/'pin'\)|'unpin'\)/g) || []).length, 2, 'only heads-ups can be pinned');
  assert.match(n, /<details class="ndone"><summary>Completed notes \(1\)<\/summary>[\s\S]*Bins out[\s\S]*done by Rach, Sat 3:10pm/);
  assert.doesNotMatch(n.slice(n.indexOf('ndone')), /noteAct/, 'done notes have no buttons');
  assert.equal(a.posts().length, 0);
});

test('Today: no notes, and a failed load keeps the rest of Today', async () => {
  const a = notesPage(undefined, { list: { open: [], done_today: [] } });
  await a.run('homeScreen()'); await flush();
  assert.match(a.el('notes').innerHTML, /No notes\. Add one/);
  const b = page(async p => p === '/notes' ? [500, { error: 'x' }] : DEFAULT);
  await b.run('homeScreen()'); await flush();
  assert.match(b.el('notes').innerHTML, /Couldn&#39;t load the notes[\s\S]*loadNotes\(\)">Try again/);
  assert.match(b.app(), /Deliveries to finish|id="dlv"/);
});

test('Melbourne dates and times: "today" follows Melbourne midnight, not UTC', async () => {
  const a = notesPage(undefined, { now: '2026-12-05T13:30:00Z' });   // Sun 6 Dec 00:30 Melbourne, still Sat in UTC
  assert.equal(a.run("noteDay('2026-12-06')"), 'today');
  assert.equal(a.run("noteDay('2026-12-07')"), 'tomorrow');
  assert.equal(a.run("noteDay('2026-12-05')"), 'Sat 5 Dec');
  assert.equal(a.run("noteWhen('2026-12-05T13:30:00Z')"), 'Sun 12:30am');
  assert.equal(a.run("noteWhen('2026-12-05T01:05:00Z')"), 'Sat 12:05pm');
  assert.equal(a.run('melDate(60)'), '2027-02-04');
});

test('add: form shows the types, departments, 280 cap, privacy line; Use soon fields only for Use soon', async () => {
  const a = notesPage();
  await a.run('homeScreen()'); await flush();
  a.run('noteForm()');
  let h = a.app();
  for (const t of ['Use-by date', 'Delivery or order', 'Reminder', 'Unfinished job', 'Heads-up', 'Café', 'Grocer', 'Gift Store', 'Garden']) assert.match(h, new RegExp(`>${t}</button>`));
  assert.match(h, /<textarea id="nf-body" rows="3" maxlength="280"/);
  assert.match(h, /All staff can read these notes across the shop’s iPads\. Leave out anything personal\./);
  assert.match(h, /Tap your name to save[\s\S]*noteSave\(0\)">Fern[\s\S]*noteSave\(1\)">Rach/);
  assert.match(h, /accept="image\/\*" capture="environment"/);
  assert.doesNotMatch(h, /nf-useby/);
  a.run("noteKind('use_soon')");
  h = a.app();
  assert.match(h, /<input id="nf-useby" type="date" min="2026-12-05" max="2027-02-03"/);
  assert.match(h, /noteUseBy\('2026-12-05'\)">Today[\s\S]*noteUseBy\('2026-12-06'\)">Tomorrow/);
  assert.match(h, /id="nf-q"[\s\S]*Scan barcode/);
  assert.match(h, /id="nf-qty"/);
  a.run("noteKind('heads_up')");
  assert.doesNotMatch(a.app(), /nf-useby|nf-qty/);
});

test('add: checks type, text and use-by before sending', async () => {
  const a = notesPage();
  await a.run('homeScreen()'); await flush();
  a.run('noteForm()');
  a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /Pick the type first/);
  a.run("noteKind('heads_up')");
  a.el('nf-body').value = '   '; a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /Type the note first/);   // v32: text is optional for Use soon only
  a.run("noteKind('use_soon')");
  a.el('nf-body').value = 'x'.repeat(281); a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /280 characters/);
  a.el('nf-body').value = 'Milk'; a.el('nf-useby').value = ''; a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /Pick the use-by date/);
  a.el('nf-useby').value = '2026-12-04'; a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /from today up to 60 days away/);
  a.el('nf-useby').value = '2027-02-04'; a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /from today up to 60 days away/);
  a.el('nf-useby').value = '2026-12-06'; a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /Pick the item: search and tap it, or type it and tap <b>Not listed\?/);   // v31
  a.el('nf-q').value = 'Ricotta'; a.run('noteItem(-1)');
  a.el('nf-qty').value = '0'; a.run('noteSave(0)');
  assert.match(a.el('nf-msg').innerHTML, /Quantity can be more than 0/);
  assert.equal(a.posts().length, 0);
});

test('add: Use soon with an item from the Running low search, qty, department and photo; success goes back to Today', async () => {
  const a = notesPage(() => [200, { ok: true, note: OPEN[0] }]);
  await a.run('homeScreen()'); await flush();
  a.run('noteForm()'); a.run("noteKind('use_soon')"); a.run("noteDept('Cafe')");
  a.el('nf-q').value = 'milk'; await a.run('noteSearch()'); await flush();
  assert.match(a.el('nf-res').innerHTML, /noteItem\(0\)"><b>Milk Test 2L[\s\S]*Not listed\?/);
  assert.ok(a.calls.some(c => c.path === '/order-items/search?q=milk'));
  a.run('noteItem(0)');
  assert.match(a.app(), /<span class="pill staff">Milk Test 2L<\/span>/);
  a.run("noteUseBy('2026-12-06')");
  a.el('nf-body').value = 'Open 2L in the walk-in'; a.el('nf-useby').value = '2026-12-06'; a.el('nf-qty').value = '2';
  a.run("NOTEF.photo = 'data:image/jpeg;base64,/9j/AAAA'");
  await a.run('noteSave(1)'); await flush();
  const p = a.posts()[0];
  assert.equal(p.path, '/notes');
  assert.match(p.body.op_id, /^op-/);
  assert.deepEqual({ ...p.body, op_id: null }, { op_id: null, by: 'Rach', kind: 'use_soon', department: 'Cafe', body: 'Open 2L in the walk-in',
    use_by: '2026-12-06', stock_item_id: 77, qty: 2, photo: 'data:image/jpeg;base64,/9j/AAAA' });
  assert.match(a.app(), /Notes for next shift/);
  assert.match(a.el('notes').innerHTML, /Note added\. Everyone sees it on Today\./);
});

test('add: "Not listed?" keeps the typed item; heads-up sends no use-by, item or qty', async () => {
  const a = notesPage(() => [200, { ok: true, note: OPEN[4] }]);
  await a.run('homeScreen()'); await flush();
  a.run('noteForm()'); a.run("noteKind('use_soon')");
  a.el('nf-q').value = 'Lemon curd'; await a.run('noteSearch()'); await flush();
  a.run('noteItem(-1)');
  assert.match(a.app(), /<span class="pill staff">Lemon curd<\/span><span class="muted">as typed/);
  a.el('nf-body').value = 'Half jar left'; a.el('nf-useby').value = '2026-12-07'; a.el('nf-qty').value = '';
  await a.run('noteSave(0)'); await flush();
  assert.equal(a.posts()[0].body.item_text, 'Lemon curd');
  assert.ok(!('qty' in a.posts()[0].body) && !('stock_item_id' in a.posts()[0].body));
  const b = notesPage(() => [200, { ok: true, note: OPEN[4] }]);
  await b.run('homeScreen()'); await flush();
  b.run('noteForm()'); b.run("noteKind('heads_up')");
  b.el('nf-body').value = 'Till 2 sticky';
  await b.run('noteSave(0)'); await flush();
  assert.deepEqual(Object.keys(b.posts()[0].body).sort(), ['body', 'by', 'department', 'kind', 'op_id']);
});

test('add: an uncertain save keeps the note and re-sends the same op_id; a changed note gets a new op_id', async () => {
  let n = 0;
  const a = notesPage(() => { n++; return n === 1 ? [503, { ok: false, code: 'uncertain', error: "The app couldn't confirm whether this note was saved." }] : n === 2 ? 'offline' : [200, { ok: true, note: OPEN[2] }]; });
  await a.run('homeScreen()'); await flush();
  a.run('noteForm()'); a.run("noteKind('unfinished')");
  a.el('nf-body').value = 'Pots half done';
  await a.run('noteSave(0)'); await flush();
  assert.match(a.el('nf-msg').innerHTML, /Tap <b>Fern<\/b> again — it won't be added twice/);
  await a.run('noteSave(0)'); await flush();
  assert.match(a.el('nf-msg').innerHTML, /No connection — this wasn't confirmed/);
  assert.equal(a.posts()[0].body.op_id, a.posts()[1].body.op_id, 'same op_id on retry');
  a.el('nf-body').value = 'Pots half done, back row left';
  await a.run('noteSave(0)'); await flush();
  assert.notEqual(a.posts()[2].body.op_id, a.posts()[0].body.op_id, 'changed note, new op_id');
  assert.match(a.el('notes').innerHTML, /Note added/);
});

test('add: a refusal shows the server message and keeps the form', async () => {
  const a = notesPage(() => [400, { ok: false, code: 'invalid', error: 'The use-by date can be up to 60 days away.' }]);
  await a.run('homeScreen()'); await flush();
  a.run('noteForm()'); a.run("noteKind('heads_up')"); a.el('nf-body').value = 'x';
  await a.run('noteSave(0)'); await flush();
  assert.match(a.el('nf-msg').innerHTML, /up to 60 days away/);
  assert.match(a.app(), /Add a note/);
});

test('Done: tap your name; already done says who; Pin and Unpin send the value', async () => {
  const a = notesPage((p, b) => p === '/notes/3/done' ? [200, { ok: true, already_done: true, note: { ...OPEN[2], done_by: 'Rach', state: 'done_today' } }]
    : [200, { ok: true, note: { ...OPEN[4], pinned: b.pinned } }]);
  await a.run('homeScreen()'); await flush();
  a.run("noteAct(3,'done')");
  assert.match(a.app(), /Tick off this note[\s\S]*Half the pots repriced[\s\S]*noteActSave\(0\)">Fern/);
  await a.run('noteActSave(0)'); await flush();
  assert.deepEqual(a.posts()[0], { path: '/notes/3/done', method: 'POST', body: { by: 'Fern' } });
  assert.match(a.el('notes').innerHTML, /Already ticked off by Rach\./);
  a.run("noteAct(5,'pin')");
  assert.match(a.app(), /Pin this heads-up[\s\S]*stays on Today until someone ticks it Done or unpins it/);
  await a.run('noteActSave(1)'); await flush();
  assert.deepEqual(a.posts()[1].body, { by: 'Rach', pinned: true });
  assert.equal(a.posts()[1].path, '/notes/5/pin');
  assert.match(a.el('notes').innerHTML, /Pinned\./);
  a.run("noteAct(4,'unpin')"); await a.run('noteActSave(0)'); await flush();
  assert.deepEqual(a.posts()[2].body, { by: 'Fern', pinned: false });
});

test('Done: a lost reply asks to tap the name again (safe to repeat)', async () => {
  const a = notesPage(() => [503, { ok: false, code: 'uncertain' }]);
  await a.run('homeScreen()'); await flush();
  a.run("noteAct(3,'done')"); await a.run('noteActSave(1)'); await flush();
  assert.match(a.el('nact-msg').innerHTML, /couldn't confirm it\. Tap <b>Rach<\/b> again/);
});

test('owner: Josh can save as Josh; Josh tab has the notes history; staff never see it', async () => {
  const hist = { today: '2026-12-20', from: '2026-11-20', notes: [
    N({ id: 6, kind: 'unfinished', body: 'Bins out', done_by: 'Rach', done_at: '2026-12-05T04:10:00Z', state: 'done' }),
    N({ id: 1, kind: 'use_soon', body: 'Open ricotta', use_by: '2026-12-04', state: 'expired' }),
    N({ id: 5, kind: 'heads_up', body: 'Till 2 sticky', state: 'expired' })] };
  const o = notesPage(undefined, { owner: true, history: [200, hist] });
  await o.run('homeScreen()'); await flush();
  o.run('noteForm()');
  assert.match(o.app(), /noteSave\(0\)">Josh[\s\S]*noteSave\(1\)">Fern/);
  await o.run('goTab("josh")'); await flush();
  assert.match(o.el('own-more').innerHTML, /onclick="notesHistory\(\)">Shift notes history/);
  await o.run('notesHistory()'); await flush();
  const h = o.app();
  assert.match(h, /Notes ticked off, cleared or removed in the last 30 days\. Only you see this\. Nothing is deleted\./);
  assert.match(h, /Bins out[\s\S]*done by Rach, Sat 3:10pm/);
  assert.match(h, /Open ricotta[\s\S]*Cleared after its use-by date \(Fri 4 Dec\)/);
  assert.match(h, /Till 2 sticky[\s\S]*Cleared after 2 days/);
  assert.doesNotMatch(h, /noteAct/, 'history is read-only');
  const s = notesPage();
  await s.run('goTab("josh")'); await flush();
  assert.doesNotMatch(s.app(), /notesHistory/);
  s.run('noteForm()');
  assert.doesNotMatch(s.app(), />Josh</);
});
