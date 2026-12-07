// Remove (v38, 7 Dec 2026): a note or calendar item added by mistake. Edge routes (notes.ts, calendar.ts) and the page:
// Remove on Today, Today's calendar cards and the calendar day panel; only the adder (or Josh on the owner key) is offered;
// the right path is posted; Josh's history shows "Removed by". Database rules: db/tests/run_remove_notes_local.sh.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';
import { noteRoute, NOTE_ROUTE } from '../supabase/functions/delivery-app/notes.ts';
import { calendarRoute, CAL_ROUTE } from '../supabase/functions/delivery-app/calendar.ts';

const staff = async () => ['Fern', 'Rach'];
function stub(reply) {
  const calls = [];
  const rpc = async (fn, args) => { calls.push({ fn, args }); if (reply === 'throw') throw new Error('network'); return { data: reply, error: null }; };
  return { rpc, calls, store: { upload: async () => ({ error: null }), sign: async () => ({}) } };
}
const nGo = (s, path, body, owner = false) => noteRoute(s.rpc, s.store, 'POST', path, async () => body, staff, owner);
const cGo = (s, path, body, owner = false) => calendarRoute(s.rpc, 'POST', path, new URLSearchParams(), async () => body, staff, owner);

test('edge: POST /notes/:id/remove and /calendar/:id/remove call the database with the name and owner flag', async () => {
  assert.ok(NOTE_ROUTE.test('/notes/3/remove')); assert.ok(CAL_ROUTE.test('/calendar/4/remove'));
  let s = stub({ http: 200, body: { ok: true, removed_by: 'Fern', note: { id: 3, kind: 'heads_up', body: 'x', state: 'removed', removed_by: 'Fern', removed_at: '2026-12-07T01:00:00Z', photo_path: 'notes/a.jpg' } } });
  let r = await nGo(s, '/notes/3/remove', { by: 'Fern' });
  assert.deepEqual(s.calls, [{ fn: 'shift_note_remove', args: { p_id: 3, p_by: 'Fern', p_owner: false } }]);
  assert.equal(r.status, 200); assert.equal(r.body.removed_by, 'Fern'); assert.equal(r.body.note.state, 'removed'); assert.equal(r.body.note.removed_by, 'Fern');
  assert.equal(JSON.stringify(r).includes('photo_path'), false);
  s = stub({ http: 403, body: { ok: false, code: 'not_yours', error: 'Only Fern or Josh can remove this.' } });
  r = await nGo(s, '/notes/3/remove', { by: 'Rach' });
  assert.equal(r.status, 403); assert.equal(r.body.code, 'not_yours');
  r = await nGo(stub({ http: 200, body: { ok: true, already_removed: true, removed_by: 'Josh' } }), '/notes/3/remove', {}, true);
  assert.equal(r.body.already_removed, true); assert.equal(r.body.removed_by, 'Josh');
  r = await nGo(stub('throw'), '/notes/3/remove', { by: 'Fern' });
  assert.equal(r.status, 503);
  r = await nGo(stub({}), '/notes/3/remove', { by: 'Nobody' });
  assert.equal(r.status, 400);

  s = stub({ http: 200, body: { ok: true, removed_by: 'Josh' } });
  r = await cGo(s, '/calendar/4/remove', {}, true);
  assert.deepEqual(s.calls, [{ fn: 'calendar_note_remove', args: { p_id: 4, p_by: 'Josh', p_owner: true } }]);
  assert.equal(r.body.removed_by, 'Josh');
  r = await cGo(stub({ http: 409, body: { ok: false, code: 'removed', error: 'This note was removed by Fern.' } }), '/calendar/4/stop', { by: 'Fern' });
  assert.equal(r.status, 409); assert.equal(r.body.code, 'removed');
  r = await cGo(stub('throw'), '/calendar/4/remove', { by: 'Fern' });
  assert.equal(r.status, 503);
});

// ---- page
const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const flush = async () => { for (let i = 0; i < 6; i++) await new Promise(r => setImmediate(r)); };
function page(routes, { owner = false } = {}) {
  const elements = new Map(), calls = [];
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, disabled: false, dataset: {} }); return elements.get(id); };
  const T = new Date('2026-12-07T22:15:00Z').getTime();
  class FakeDate extends Date { constructor(...a) { super(...(a.length ? a : [T])); } static now() { return T; } }
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : owner && k === 'pd_owner' ? 'e'.repeat(48) : null), setItem() {} },
    window: { scrollTo() {} }, navigator: {},
    document: { getElementById: el, querySelector: () => null, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date: FakeDate, Math, JSON, Promise,
    crypto: { randomUUID: () => 'op-' + Math.random().toString(36).slice(2) },
    fetch: async (url, opts = {}) => {
      const path = url.replace(/^https:\/\/[^/]+\/functions\/v1\/[^/]+/, ''), body = opts.body ? JSON.parse(opts.body) : null;
      calls.push({ path, method: opts.method || 'GET', body });
      const r = await routes(path, body);
      return { ok: r[0] >= 200 && r[0] < 300, status: r[0], json: async () => r[1] };
    },
  });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  return { run, el, app: () => el('app').innerHTML, posts: () => calls.filter(c => c.method === 'POST') };
}
const CN = (o) => ({ kind: 'reminder', department: null, supplier: null, body: 'Order candles', repeat: 'once', weekdays: [],
  start_on: '2026-12-08', end_on: null, created_by: 'Fern', created_at: '2026-12-06T00:00:00Z', stopped: false, state: 'open', marked_by: null, marked_at: null, ...o });
const UB = { id: 9, kind: 'use_soon', department: 'Cafe', body: '', item: 'Ricotta 1kg', qty: 2, use_by: '2026-12-08', created_by: 'Rach',
  created_at: '2026-12-06T00:00:00Z', done_by: null, done_at: null, urgent: true, state: 'open' };
const SH = { id: 21, kind: 'heads_up', day: '2026-12-08', department: 'Cafe', body: 'Coffee machine dripping', created_by: 'Fern',
  created_at: '2026-12-07T22:00:00Z', done_by: null, done_at: null, pinned: false, state: 'open' };
const CAL = { ok: true, owner: false, staff: ['Fern', 'Rach'], today: '2026-12-08', from: '2026-11-24', to: '2027-01-04', use_by: [UB],
  notes: [CN({ id: 4, day: '2026-12-08' }), CN({ id: 5, day: '2026-12-08', repeat: 'weekly', weekdays: [2], body: 'PFD order', kind: 'delivery', state: 'done', marked_by: 'Rach' })],
  shift: [SH], deliveries: {}, suppliers: [] };
function shop(onPost, owner = false) {
  return page(async (p, b) => {
    if (p.startsWith('/calendar?')) return [200, { ...CAL, owner }];
    if (p === '/notes' && !b) return [200, { owner, staff: ['Fern', 'Rach'], today: '2026-12-08', open: [{ ...UB, photo_url: null, has_photo: false }, { ...SH }], done_today: [] }];
    if (b) return onPost(p, b);
    return [200, { owner, items: [], cards: [], recent: [], months: [], staff: ['Fern', 'Rach'] }];
  }, { owner });
}

test('page: Remove on the calendar day panel for every kind; one-day notes no longer use Stop; repeating keep Stop repeating', async () => {
  const p = shop(() => [500, {}]);
  await flush();
  p.run("calendarScreen({ sel: '2026-12-08' })"); await flush();
  const side = p.app().split('id="cal-day"')[1];
  for (const x of ["rmAsk('note',9,'cal')", "rmAsk('note',21,'cal')", "rmAsk('cal',4,'cal')", "rmAsk('cal',5,'cal')"]) assert.ok(side.includes(x), x);
  assert.doesNotMatch(side, /calAct\(4,'2026-12-08','stop'/);
  assert.match(side, /calAct\(5,'2026-12-08','stop','cal'\)">Stop repeating/);
  assert.doesNotMatch(side, /Remove note/);
});

test('page: only the person who added it is offered; posts /calendar/:id/remove; back to the calendar with "Removed."', async () => {
  const p = shop((path, b) => path === '/calendar/4/remove' ? [200, { ok: true, removed_by: b.by }] : [500, {}]);
  await flush();
  p.run("calendarScreen({ sel: '2026-12-08' })"); await flush();
  p.run("rmAsk('cal',4,'cal')");
  const a = p.app();
  assert.match(a, /Remove this\?/); assert.match(a, /Order candles/); assert.match(a, /tap <b>Done<\/b> instead/);
  assert.match(a, /rmSave\(0\)">Fern</); assert.doesNotMatch(a, />Rach</);
  assert.match(a, /Only Fern or Josh can remove it/);
  p.run('rmSave(0)'); await flush();
  assert.deepEqual(p.posts().map(c => [c.path, c.body]), [['/calendar/4/remove', { by: 'Fern' }]]);
  assert.match(p.app(), /Removed\./);
});

test('page: a repeating note explains past days go too and points at Stop repeating', async () => {
  const p = shop(() => [500, {}]);
  await flush();
  p.run("calendarScreen({ sel: '2026-12-08' })"); await flush();
  p.run("rmAsk('cal',5,'cal')");
  assert.match(p.app(), /every week, past days too/); assert.match(p.app(), /Stop repeating/);
});

test('page: Today note card has Remove; a name not allowed gets "Ask one of them"; Josh on the owner key sees Josh', async () => {
  let p = shop(() => [500, {}]);
  await flush();
  p.run('loadNotes()'); await flush();
  assert.match(p.el('notes').innerHTML, /rmAsk\('note',9,'today'\)/);
  assert.match(p.el('notes').innerHTML, /rmAsk\('note',21,'today'\)/);
  p.run("rmAsk('note',9,'today')");
  assert.match(p.app(), /Ricotta 1kg ×2 — use by today/); assert.match(p.app(), /rmSave\(0\)">Rach</);
  // the adder isn't on this iPad's list
  p.run("NOTES.open[0].created_by = 'Greta'"); p.run("rmAsk('note',9,'today')");
  assert.match(p.app(), /Only Greta or Josh can remove this\. Ask one of them\./); assert.doesNotMatch(p.app(), /rmSave\(/);
  p = shop((path, b) => path === '/notes/21/remove' ? [200, { ok: true, removed_by: b.by }] : [500, {}], true);
  await flush();
  p.run('loadNotes()'); await flush();
  p.run("rmAsk('note',21,'today')");
  assert.match(p.app(), /rmSave\(0\)">Josh</); assert.match(p.app(), /rmSave\(1\)">Fern</);
  p.run('rmSave(0)'); await flush();
  assert.deepEqual(p.posts().map(c => [c.path, c.body]), [['/notes/21/remove', { by: 'Josh' }]]);
});

test('page: a refusal shows the words; a lost reply asks to tap again', async () => {
  let n = 0;
  const p = shop(() => (++n === 1 ? [409, { ok: false, code: 'removed', error: 'This note was removed by Rach.' }] : [503, { ok: false, code: 'uncertain' }]));
  await flush();
  p.run("calendarScreen({ sel: '2026-12-08' })"); await flush();
  p.run("rmAsk('note',21,'cal')");
  p.run('rmSave(0)'); await flush();
  assert.match(p.el('rm-msg').innerHTML, /This note was removed by Rach\./);
  p.run('rmSave(0)'); await flush();
  assert.match(p.el('rm-msg').innerHTML, /Tap <b>Fern<\/b> again/);
});
