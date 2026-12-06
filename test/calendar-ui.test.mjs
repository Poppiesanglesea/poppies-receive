// Calendar (v35): page logic in a vm with a stubbed fetch and clock (Tue 8 Dec 2026 9:15am Melbourne). Date maths,
// Coming up strip and today's calendar notes on Today, the calendar day panel, the add form's request, and the
// Use soon flash. The full flow against a real database is scripts/smoke-calendar.mjs.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const SAT = '2026-12-07T22:15:00Z';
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

const CN = (o) => ({ kind: 'delivery', department: 'Cafe', supplier: 'PFD', body: 'Check the PFD order', repeat: 'weekly', weekdays: [2],
  start_on: '2026-12-08', end_on: null, created_by: 'Fern', created_at: '2026-12-06T00:00:00Z', stopped: false, state: 'open', marked_by: null, marked_at: null, ...o });
const UB = (o) => ({ kind: 'use_soon', department: 'Cafe', body: '', item: 'Ricotta 1kg', qty: 2, created_by: 'Rach', created_at: '2026-12-06T00:00:00Z',
  done_by: null, done_at: null, urgent: false, state: 'open', ...o });
const CALR = { ok: true, owner: false, staff: ['Fern', 'Rach'], today: '2026-12-08', from: '2026-12-08', to: '2026-12-14',
  use_by: [UB({ id: 9, use_by: '2026-12-08' }), UB({ id: 10, use_by: '2026-12-12', item: 'Pesto' })],
  notes: [CN({ id: 4, day: '2026-12-08' }), CN({ id: 5, day: '2026-12-08', repeat: 'once', weekdays: [], body: 'Wedding rolls', state: 'done', marked_by: 'Rach' })],
  deliveries: { Tue: ['PFD', 'Riverina', "Harvey's"] }, suppliers: ['PFD', 'Riverina'] };
function calPage(onPost = () => [500, {}], opt = {}) {
  return page(async (p, b) => {
    if (p.startsWith('/calendar?')) return [200, { ...CALR, owner: !!opt.owner }];
    if (p === '/notes' && !b) return [200, { owner: !!opt.owner, staff: ['Fern', 'Rach'], today: '2026-12-08', open: [], done_today: [] }];
    if (b) return onPost(p, b);
    return [200, { owner: !!opt.owner, items: [], cards: [], recent: [], months: [], staff: ['Fern', 'Rach'] }];
  }, opt);
}

test('date helpers: Monday weeks, adding days across months and daylight saving', () => {
  const p = calPage();
  assert.equal(p.run("calDow('2026-12-08')"), 2);
  assert.equal(p.run("calDow('2026-12-13')"), 7);
  assert.equal(p.run("calMonday('2026-12-13')"), '2026-12-07');
  assert.equal(p.run("calAdd('2026-12-30', 3)"), '2027-01-02');
  assert.equal(p.run("calAdd('2027-04-03', 2)"), '2027-04-05');   // DST ends in Melbourne on 4 Apr 2027
  assert.equal(p.run("calRepeatText({ repeat: 'fortnightly', weekdays: [1, 5] })"), 'Every 2 weeks on Mon, Fri');
  assert.equal(p.run("calRepeatText({ repeat: 'weekly', weekdays: [4], end_on: '2027-01-28' })"), 'Every Thursday until 28 Jan');
});

test('Today: Coming up strip and today\'s open calendar note with Done / Skip today; marked ones as a line', async () => {
  const p = calPage();
  await flush();
  const asks = p.calls.filter(c => c.path.startsWith('/calendar?'));
  assert.equal(asks.length, 1); assert.equal(asks[0].path, '/calendar?from=2026-11-24&to=2027-01-04');   // 2 weeks back, 42 days
  const strip = p.el('calstrip').innerHTML;
  assert.match(strip, /Today · Tue 8/); assert.match(strip, /Ricotta 1kg ×2/); assert.doesNotMatch(strip, /Riverina/);
  assert.equal((strip.match(/data-day="/g) || []).length, 42);
  assert.equal((strip.match(/class="past"/g) || []).length, 14);
  assert.match(strip, /class="today" data-day="2026-12-08"/); assert.match(strip, /Tue, 24 Nov|Tue 24 Nov/);
  assert.match(strip, /calStripScroll\(-1\)/); assert.match(strip, /calStripScroll\(1\)/);
  const t = p.el('caltoday').innerHTML;
  assert.match(t, /Delivery or order/); assert.match(t, /Skip today/); assert.match(t, /✓ Done: Wedding rolls — Rach/);
  assert.doesNotMatch(t, /calAct\(5/);
});

test('calendar: day panel actions follow the day and state', async () => {
  const p = calPage();
  await flush();
  p.run("calendarScreen({ sel: '2026-12-08' })"); await flush();
  const side = p.app();
  assert.match(side, /Tuesday 8 December/);
  assert.match(side, /calAct\(4,'2026-12-08','done','cal'\)/);
  assert.match(side, /calAct\(4,'2026-12-08','skip','cal'\)/);
  assert.match(side, /Done by Rach/);
  assert.doesNotMatch(side, /calAct\(5,'2026-12-08','(done|skip)'/);
  assert.match(side, /calAct\(9,'2026-12-08','ubdone','cal'\)/);
  assert.doesNotMatch(p.app(), /Usually delivers|Riverina/);
});

test('add form: weekly note request; a lost reply is re-sent exactly whoever taps; changed details warn once, then use a new op_id', async () => {
  let n = 0;
  const p = calPage((path, b) => { n++; return n <= 2 ? [503, { ok: false, code: 'uncertain', error: 'Not confirmed.' }] : [200, { ok: true, note: CN({ id: 7, day: '2026-12-10' }) }]; });
  await flush();
  p.run("calForm('2026-12-10'); calSet('kind','delivery'); calSupPick(CALN.suppliers.indexOf('Riverina')); calSet('repeat','weekly')");
  p.el('cf-body').value = '  Extra eggs  '; p.el('cf-start').value = '2026-12-10'; p.el('cf-end').value = '';
  await p.run('calendarSave(0)'); await flush();
  const first = p.posts()[0];
  assert.equal(first.path, '/calendar');
  assert.deepEqual({ ...first.body, op_id: 'x' }, { op_id: 'x', by: 'Fern', kind: 'delivery', department: null, supplier: 'Riverina', body: 'Extra eggs',
    repeat: 'weekly', start: '2026-12-10', weekdays: [4] });
  await p.run('calendarSave(1)'); await flush();   // a different name taps: same request, same name
  assert.deepEqual(p.posts()[1].body, first.body, 'exact same request on retry');
  p.el('cf-body').value = 'Extra eggs and milk';
  await p.run('calendarSave(0)'); await flush();
  assert.equal(p.posts().length, 2, 'changed after an unconfirmed save: warned, nothing sent');
  assert.match(p.el('cf-msg').innerHTML, /may already be on the calendar/);
  await p.run('calendarSave(0)'); await flush();
  assert.notEqual(p.posts()[2].body.op_id, first.body.op_id);
  assert.equal(p.posts()[2].body.body, 'Extra eggs and milk');
});

test('repeating note summary names the first day (fortnightly counts from the Monday of the start week)', async () => {
  const p = calPage(() => [200, { ok: true }]);
  await flush();
  assert.equal(p.run("calFirst({ repeat: 'weekly', days: [2], start: '2026-12-06', end: '' })"), '2026-12-08');
  assert.equal(p.run("calFirst({ repeat: 'fortnightly', days: [1, 5], start: '2026-12-09', end: '' })"), '2026-12-11');
  assert.equal(p.run("calFirst({ repeat: 'fortnightly', days: [1], start: '2026-12-09', end: '' })"), '2026-12-21');
  assert.equal(p.run("calFirst({ repeat: 'weekly', days: [1], start: '2026-12-09', end: '2026-12-12' })"), null);
  assert.match(p.run("calSummary({ repeat: 'fortnightly', days: [1], start: '2026-12-09', end: '' })"), /First one Mon 21 Dec/);
});

test('calendar: a late reply for another screen does not replace the data; a failed load reloads on pick', async () => {
  let gets = 0;
  const p = page(async (path, b) => {
    if (path.startsWith('/calendar?')) { gets++; return gets === 1 ? [200, { ...CALR }] : gets === 2 ? [200, { ...CALR, notes: [] }] : [503, { ok: false }]; }
    if (path === '/notes' && !b) return [200, { owner: false, staff: ['Fern', 'Rach'], today: '2026-12-08', open: [], done_today: [] }];
    return [200, { owner: false, items: [], cards: [], recent: [], months: [], staff: ['Fern', 'Rach'] }];
  });
  await flush();
  const before = p.run('CALN.notes.length');
  assert.ok(before > 0);
  p.run('loadCalStrip(); VIEW++');   // left Today while the reply was on its way
  await flush();
  assert.equal(gets, 2); assert.equal(p.run('CALN.notes.length'), before, 'late reply ignored');
  await p.run('calendarScreen()'); await flush();   // this load fails
  assert.equal(p.run('CALV.loaded'), false);
  const k = gets; await p.run("calPick('2026-12-09')"); await flush();
  assert.ok(gets > k, 'picking a day after a failed load fetches again');
});

test('add form: one-day note sends no weekdays or end; Use-by date opens the Use soon form on that date', async () => {
  const p = calPage(() => [200, { ok: true, note: CN({ id: 8, day: '2026-12-11', repeat: 'once' }) }]);
  await flush();
  p.run("calForm('2026-12-11'); calSet('kind','reminder')");
  p.el('cf-body').value = 'Stocktake'; p.el('cf-start').value = '2026-12-11';
  await p.run('calendarSave(1)'); await flush();
  const b = p.posts()[0].body;
  assert.equal(b.repeat, 'once'); assert.equal('weekdays' in b, false); assert.equal('end' in b, false); assert.equal(b.by, 'Rach');
  p.el('cf-start').value = '2026-12-20';   // the fake DOM keeps the last form's inputs
  p.run("calForm('2026-12-20'); calSet('kind','use_soon')");
  assert.equal(p.run('NOTEF.kind'), 'use_soon'); assert.equal(p.run('NOTEF.useBy'), '2026-12-20'); assert.equal(p.run('NOTEF.back'), 'cal');
});

test('Use soon saved with a use-by more than 3 days away: flash says when it reaches Today', async () => {
  const p = calPage(() => [200, { ok: true, note: { id: 30, kind: 'use_soon' } }]);
  await flush();
  p.run("noteForm({ kind: 'use_soon', useBy: '2026-12-19' }); NOTEF.itemText = 'Sourdough'");
  p.el('nf-body').value = ''; p.el('nf-useby').value = '2026-12-19'; p.el('nf-qty').value = '';
  await p.run('noteSave(0)'); await flush();
  assert.match(p.el('notes').innerHTML, /on the calendar now, and shows on Today from Wed 16 Dec/);
});

test('supplier box: matches as you type (starts-with first), picks from the list, a typed-only name is not sent', async () => {
  const p = calPage(() => [200, { ok: true, note: CN({ id: 7, day: '2026-12-10' }) }]);
  await flush();
  p.run("CALN.suppliers = ['Biodynamic', 'PFD', 'Riverina', 'Wonder Pies']; calForm('2026-12-10'); calSet('kind','delivery')");
  assert.deepEqual([...p.run("calSupMatches('i')")], ['Biodynamic', 'Riverina', 'Wonder Pies']);
  assert.deepEqual([...p.run("calSupMatches('r')")], ['Riverina', 'Wonder Pies']);
  assert.deepEqual([...p.run("calSupMatches('  ')")], []);
  p.run("calSupQ('zz')");
  assert.match(p.el('cf-sup-res').innerHTML, /No supplier matches/);
  p.el('cf-body').value = 'Extra eggs'; p.el('cf-start').value = '2026-12-10'; p.el('cf-sup-q').value = 'zz';
  await p.run('calendarSave(0)'); await flush();
  assert.equal(p.posts().length, 0);
  assert.match(p.el('cf-msg').innerHTML, /Tap the supplier in the list/);
  p.run("calSupPick(2)");
  assert.equal(p.run('CALNF.sup'), 'Riverina');
  await p.run('calendarSave(0)'); await flush();
  assert.equal(p.posts()[0].body.supplier, 'Riverina');
});

test('use-by dates for a delivery: an unconfirmed line is re-sent exactly and kept after Back; Today chip; no duplicates', async () => {
  const sent = [];
  let reply = [503, { ok: false, code: 'uncertain', error: 'Not confirmed.' }];
  const p = page(async (path, b) => {
    if (path.startsWith('/calendar?')) return [200, { ...CALR }];
    if (path === '/notes' && !b) return [200, { owner: false, staff: ['Fern', 'Rach'], today: '2026-12-08', open: [], done_today: [] }];
    if (path.startsWith('/recent-deliveries/')) return [200, { supplier: 'PFD', invoice_date: '2026-12-08', lines: [
      { line_no: 1, status: 'booked', stock_name: 'Ricotta 1kg', stock_item_id: 11, description: 'RICOTTA', department: 'Cafe' },
      { line_no: 2, status: 'unbooked', description: 'Cream 2L', department: 'Cafe' }] }];
    if (path === '/notes' && b) { sent.push(b); return reply; }
    return [200, { owner: false, items: [], cards: [], recent: [], months: [], staff: ['Fern', 'Rach'] }];
  });
  await flush();
  await p.run("ubScreen('s1', 'delivery')"); await flush();
  p.run("ubPick(1, '2026-12-08')");
  assert.ok(p.app().includes(`class="secondary small on" onclick="ubPick(1,'2026-12-08')">Today<`));
  await p.run('ubSave(0)'); await flush();
  assert.equal(sent.length, 1); assert.equal(sent[0].use_by, '2026-12-08'); assert.equal(sent[0].stock_item_id, 11); assert.equal(sent[0].by, 'Fern');
  p.run("ubPick(1, '2026-12-10')");   // date is locked while unconfirmed
  assert.equal(p.run('UBF.picks[1]'), '2026-12-08');
  await p.run("ubScreen('s1', 'delivery')"); await flush();   // Back and in again
  reply = [200, { ok: true, note: { id: 40 } }];
  await p.run('ubSave(1)'); await flush();   // Rach taps: same request as Fern's
  assert.equal(sent.length, 2); assert.deepEqual(sent[1], sent[0]);
  assert.equal(p.run('UBF.saved[1]'), '2026-12-08');
  await p.run('ubSave(1)'); await flush();
  assert.equal(sent.length, 2, 'nothing left to send');
});

test('one list of 5 types on both Add screens; switching keeps the day, department and note', async () => {
  const p = calPage();
  await flush();
  const types = (h) => [...h.matchAll(/onclick="pickType\('(\w+)'\)">([^<]+)</g)].map(m => m[2]);
  const ALL = ['Use-by date', 'Delivery or order', 'Reminder', 'Heads-up', 'Unfinished job'];
  p.run("calForm('2026-12-20')"); p.el('cf-start').value = '2026-12-20'; p.el('cf-body').value = '';   // fake DOM keeps inputs
  assert.deepEqual(types(p.app()), ALL);
  p.run("calSet('dept','Garden'); pickType('use_soon')");
  assert.match(p.app(), /<h2>Add a note<\/h2>/); assert.deepEqual(types(p.app()), ALL);
  assert.equal(p.run('NOTEF.kind'), 'use_soon'); assert.equal(p.run('NOTEF.useBy'), '2026-12-20'); assert.equal(p.run('NOTEF.dept'), 'Garden');
  p.el('nf-body').value = 'Order more pots';
  p.run("pickType('reminder')");
  assert.equal(p.run('CALNF.kind'), 'reminder'); assert.equal(p.run('CALNF.start'), '2026-12-20'); assert.equal(p.run('CALNF.body'), 'Order more pots');
  assert.equal(p.run('CALNF.back'), 'cal');
  p.run('noteForm()');   // Today's Add a note: same five
  assert.deepEqual(types(p.app()), ALL);
  p.run("pickType('delivery')");
  assert.equal(p.run('CALNF.back'), 'today'); assert.match(p.app(), /CALNF=null;homeScreen\(\)">Cancel/);
});

test('calendar: Heads-up and Unfinished job notes show on the day added (chips, day panel, legend); Done posts to /notes', async () => {
  const SH = (o) => ({ kind: 'heads_up', day: '2026-12-08', department: 'Cafe', body: 'Coffee machine dripping', created_by: 'Fern',
    created_at: '2026-12-07T22:00:00Z', done_by: null, done_at: null, pinned: false, state: 'open', ...o });
  const shift = [SH({ id: 21 }), SH({ id: 22, kind: 'unfinished', body: 'Half the cool room cleaned', done_by: 'Rach', done_at: '2026-12-08T01:00:00Z', state: 'done_today' }),
    SH({ id: 23, day: '2026-12-10', body: 'Other day' })];
  const p = page(async (path, b) => {
    if (path.startsWith('/calendar?')) return [200, { ...CALR, shift }];
    if (path === '/notes/21/done') return [200, { ok: true, note: { ...SH({ id: 21 }), done_by: 'Fern', done_at: '2026-12-08T00:00:00Z' } }];
    if (path === '/notes' && !b) return [200, { owner: false, staff: ['Fern', 'Rach'], today: '2026-12-08', open: [], done_today: [] }];
    return [200, { owner: false, items: [], cards: [], recent: [], months: [], staff: ['Fern', 'Rach'] }];
  });
  await flush();
  p.run("calendarScreen({ sel: '2026-12-08' })"); await flush();
  const a = p.app(), chips = p.run("calChips(CALN, '2026-12-08', 0)");
  assert.match(chips, /<span class="ct hu">Coffee machine dripping<\/span>/);
  assert.match(chips, /<span class="ct uf off">Half the cool room cleaned<\/span>/);
  assert.match(a, /<span class="ct hu">Other day<\/span>/);
  assert.match(a, /<span class="ct hu">Heads-up<\/span><span class="ct uf">Unfinished job<\/span>/);
  const side = p.el('app').innerHTML.split('id="cal-day"')[1];
  assert.match(side, /Heads-up/); assert.match(side, /Unfinished job/);
  assert.match(side, /done by Rach/);
  assert.match(side, /calAct\(21,'2026-12-08','ubdone','cal'\)/);
  assert.doesNotMatch(side, /calAct\(22,/);
  assert.doesNotMatch(side, /Other day/);
  p.run("calAct(21,'2026-12-08','ubdone','cal')");
  assert.match(p.app(), /Coffee machine dripping/);
  p.run('calActSave(0)'); await flush();
  assert.deepEqual(p.posts().map(c => [c.path, c.body]), [['/notes/21/done', { by: 'Fern' }]]);
});

test('calendar: an older server with no shift list still draws', async () => {
  const p = calPage(); await flush();
  p.run("calendarScreen({ sel: '2026-12-08' })"); await flush();
  assert.match(p.app(), /Tuesday 8 December/);
  assert.doesNotMatch(p.app(), /class="ct hu">(?!Heads-up)/);
});
