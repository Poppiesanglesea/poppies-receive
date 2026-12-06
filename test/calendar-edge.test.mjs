// Calendar (v35): Edge routing/validation (calendar.ts) with a stubbed rpc. The database functions are the authority
// (db/tests/calendar_test.sql covers repeats, marks, stopping and the Today window); these check that malformed requests
// never reach them, replies are allowlisted, names are checked and lost writes are "uncertain".
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { calendarRoute, CAL_ROUTE } from '../supabase/functions/delivery-app/calendar.ts';

const OP = '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
const staff = async () => ['Fern', 'Rach'];
function stub(reply) {
  const calls = [];
  const rpc = async (fn, args) => { calls.push({ fn, args }); if (reply === 'throw') throw new Error('network'); return typeof reply === 'function' ? reply(fn, args) : reply; };
  return { rpc, calls };
}
const q = (s) => new URLSearchParams(s);
const go = (s, method, path, body, owner = false, query = '') => calendarRoute(s.rpc, method, path, q(query), async () => body, staff, owner);
const CN = { id: 4, day: '2026-12-08', kind: 'delivery', department: 'Cafe', supplier: 'PFD', body: 'Wedding rolls', repeat: 'weekly',
  weekdays: [2], start_on: '2026-12-08', end_on: null, created_by: 'Fern', created_at: '2026-12-06T00:00:00Z', stopped: false,
  state: 'open', marked_by: null, marked_at: null, op_body: { secret: 1 } };
const UB = { id: 9, kind: 'use_soon', department: 'Cafe', body: '', use_by: '2026-12-09', item: 'Ricotta 1kg', qty: 2,
  photo_path: 'notes/x.jpg', created_by: 'Rach', created_at: '2026-12-06T00:00:00Z', done_by: null, done_at: null, urgent: false, state: 'open' };
const RANGE = { data: { http: 200, body: { ok: true, today: '2026-12-06', from: '2026-11-30', to: '2027-01-10', use_by: [UB], notes: [CN],
  deliveries: { Tue: ['PFD', 'Riverina'], Funday: ['X'], Thu: 'bad' }, suppliers: ['PFD', 'Riverina', 7] } }, error: null };
const ok = (note = CN) => ({ data: { http: 200, body: { ok: true, note } }, error: null });
const ADD = { op_id: OP, by: 'Fern', kind: 'delivery', department: 'Cafe', supplier: ' PFD ', body: '  Wedding rolls ', repeat: 'weekly',
  weekdays: [2], start: '2026-12-08' };

test('routes: only /calendar paths', async () => {
  const s = stub(RANGE);
  for (const p of ['/calendars', '/calendar/x', '/calendar/1', '/calendar/1/delete', '/calendar/abc/done']) assert.equal(await go(s, 'GET', p), null);
  assert.ok(CAL_ROUTE.test('/calendar') && CAL_ROUTE.test('/calendar/12/skip'));
  assert.equal(s.calls.length, 0);
});

test('GET /calendar: dates checked, reply allowlisted, no photo path', async () => {
  const s = stub(RANGE);
  for (const qs of ['', 'from=2026-12-01', 'from=2026-12-01&to=2026-13-01', 'from=2026-02-30&to=2026-03-01', 'from=x&to=y']) {
    const r = await go(s, 'GET', '/calendar', null, false, qs);
    assert.equal(r.status, 400, qs);
  }
  assert.equal(s.calls.length, 0);
  const r = await go(s, 'GET', '/calendar', null, false, 'from=2026-11-30&to=2027-01-10');
  assert.equal(r.status, 200);
  assert.deepEqual(s.calls[0], { fn: 'calendar_range', args: { p_from: '2026-11-30', p_to: '2027-01-10' } });
  assert.deepEqual(r.body.staff, ['Fern', 'Rach']);
  assert.equal(r.body.notes[0].body, 'Wedding rolls');
  assert.equal('op_body' in r.body.notes[0], false);
  assert.equal('photo_path' in r.body.use_by[0], false);
  assert.equal(JSON.stringify(r.body).includes('notes/x.jpg'), false);
  assert.deepEqual(r.body.deliveries, { Tue: ['PFD', 'Riverina'] });
  assert.deepEqual(r.body.suppliers, ['PFD', 'Riverina']);
});

test('GET /calendar: database refusal is a 400 with its words; failure is a 500', async () => {
  let r = await go(stub({ data: { http: 400, body: { ok: false, error: 'Pick up to 6 weeks.' } }, error: null }), 'GET', '/calendar', null, false, 'from=2026-11-01&to=2027-01-10');
  assert.equal(r.status, 400); assert.equal(r.body.error, 'Pick up to 6 weeks.');
  r = await go(stub({ data: null, error: { message: 'relation does not exist' } }), 'GET', '/calendar', null, false, 'from=2026-12-01&to=2026-12-07');
  assert.equal(r.status, 500); assert.equal(JSON.stringify(r.body).includes('relation'), false);
  r = await go(stub('throw'), 'GET', '/calendar', null, false, 'from=2026-12-01&to=2026-12-07');
  assert.equal(r.status, 500);
});

test('POST /calendar: add is validated before the database', async () => {
  const bad = [
    [{ ...ADD, by: 'Nobody' }, 'Pick your name first.'], [{ ...ADD, by: 'Josh' }, 'Pick your name first.'],
    [{ ...ADD, op_id: 'x' }, 'Missing op_id.'], [{ ...ADD, kind: 'use_soon' }, null], [{ ...ADD, department: 'Kitchen' }, 'Unknown department.'],
    [{ ...ADD, body: ' ​ ' }, 'Type the note first.'], [{ ...ADD, body: 'a'.repeat(281) }, null], [{ ...ADD, repeat: 'daily' }, null],
    [{ ...ADD, start: '2026-12-32' }, 'Pick the date.'], [{ ...ADD, weekdays: [] }, 'Pick the day or days of the week.'],
    [{ ...ADD, weekdays: [0] }, 'Pick the day or days of the week.'], [{ ...ADD, weekdays: ['2'] }, 'Pick the day or days of the week.'],
    [{ ...ADD, end: '2026-02-30' }, 'Pick the end date again.'], [{ ...ADD, repeat: 'once' }, 'A one-day note has no weekdays or end date.'],
    [{ ...ADD, repeat: 'once', weekdays: null, end: '2026-12-09' }, 'A one-day note has no weekdays or end date.'], ['nope', 'Bad request.'],
  ];
  const s = stub(ok());
  for (const [b, msg] of bad) {
    const r = await go(s, 'POST', '/calendar', b);
    assert.equal(r.status, 400, JSON.stringify(b).slice(0, 80));
    if (msg) assert.equal(r.body.error, msg);
  }
  assert.equal(s.calls.length, 0);
});

test('POST /calendar: add sends the trimmed fields; Josh only with the owner key', async () => {
  const s = stub(ok());
  let r = await go(s, 'POST', '/calendar', ADD);
  assert.equal(r.status, 200); assert.equal(r.body.ok, true); assert.equal(r.body.note.id, 4);
  assert.deepEqual(s.calls[0], { fn: 'calendar_note_add', args: { p_op_id: OP, p_kind: 'delivery', p_department: 'Cafe', p_supplier: 'PFD',
    p_body: 'Wedding rolls', p_repeat: 'weekly', p_weekdays: [2], p_start: '2026-12-08', p_end: null, p_by: 'Fern', p_owner: false } });
  r = await go(s, 'POST', '/calendar', { ...ADD, repeat: 'once', weekdays: [], end: '', supplier: '', by: '' }, true);
  assert.equal(r.status, 200);
  assert.deepEqual({ ...s.calls[1].args, p_op_id: 0 }, { p_op_id: 0, p_kind: 'delivery', p_department: 'Cafe', p_supplier: null, p_body: 'Wedding rolls',
    p_repeat: 'once', p_weekdays: null, p_start: '2026-12-08', p_end: null, p_by: 'Josh', p_owner: true });
});

test('POST /calendar: database answers pass through; lost writes are uncertain', async () => {
  let r = await go(stub({ data: { http: 409, body: { ok: false, code: 'op_conflict', error: 'This was already sent with different details.', extra: 'x' } }, error: null }), 'POST', '/calendar', ADD);
  assert.equal(r.status, 409); assert.equal(r.body.code, 'op_conflict'); assert.equal('extra' in r.body, false);
  r = await go(stub({ data: { http: 200, body: { ok: true, replayed: true, note: CN } }, error: null }), 'POST', '/calendar', ADD);
  assert.equal(r.body.replayed, true);
  r = await go(stub('throw'), 'POST', '/calendar', ADD);
  assert.equal(r.status, 503); assert.equal(r.body.code, 'uncertain');
  r = await go(stub({ data: null, error: { message: 'timeout' } }), 'POST', '/calendar', ADD);
  assert.equal(r.status, 503);
  r = await go(stub({ data: { http: 418, body: {} }, error: null }), 'POST', '/calendar', ADD);
  assert.equal(r.status, 500);
});

test('POST /calendar/:id/done|skip|stop', async () => {
  const s = stub(ok({ ...CN, state: 'skipped', marked_by: 'Rach' }));
  let r = await go(s, 'POST', '/calendar/4/skip', { by: 'Rach', day: '2026-12-15' });
  assert.equal(r.status, 200); assert.equal(r.body.note.state, 'skipped');
  assert.deepEqual(s.calls[0], { fn: 'calendar_note_mark', args: { p_id: 4, p_day: '2026-12-15', p_action: 'skipped', p_by: 'Rach', p_owner: false } });
  r = await go(s, 'POST', '/calendar/4/done', { by: 'Rach', day: '2026-12-08' });
  assert.equal(s.calls[1].args.p_action, 'done');
  r = await go(s, 'POST', '/calendar/4/done', { by: 'Rach' });
  assert.equal(r.status, 400); assert.equal(r.body.error, 'Which day?');
  r = await go(s, 'POST', '/calendar/4/done', { by: 'Nobody', day: '2026-12-08' });
  assert.equal(r.body.error, 'Pick your name first.');
  assert.equal(s.calls.length, 2);
  const st = stub({ data: { http: 403, body: { ok: false, code: 'not_yours', error: 'Only Fern or Josh can stop this note.' } }, error: null });
  r = await go(st, 'POST', '/calendar/4/stop', { by: 'Rach' });
  assert.equal(r.status, 403); assert.equal(r.body.code, 'not_yours');
  assert.deepEqual(st.calls[0], { fn: 'calendar_note_stop', args: { p_id: 4, p_by: 'Rach', p_owner: false } });
  r = await go(stub({ data: { http: 200, body: { ok: true, stopped_by: 'Josh' } }, error: null }), 'POST', '/calendar/4/stop', {}, true);
  assert.equal(r.body.stopped_by, 'Josh');
  r = await go(stub('throw'), 'POST', '/calendar/4/stop', { by: 'Rach' });
  assert.equal(r.status, 503);
  r = await go(s, 'GET', '/calendar/4/stop');
  assert.equal(r.status, 405);
  r = await go(s, 'DELETE', '/calendar');
  assert.equal(r.status, 405);
});

test('GET /calendar (v37): Heads-up / Unfinished job notes allowlisted; use_soon and photos dropped; missing key is []', async () => {
  const HU = { id: 11, kind: 'heads_up', day: '2026-12-06', department: 'Cafe', body: 'Coffee machine dripping', use_by: null,
    photo_path: 'notes/hu.jpg', created_by: 'Fern', created_at: '2026-12-05T23:00:00Z', done_by: null, done_at: null, pinned: true, state: 'open' };
  const UF = { ...HU, id: 12, kind: 'unfinished', body: 'Half the cool room', pinned: false, done_by: 'Rach', done_at: '2026-12-06T03:00:00Z', state: 'done_today' };
  const body = { ...RANGE.data.body, shift: [HU, UF, { ...UB, day: '2026-12-06' }, 'junk', { ...HU, id: 13, kind: 'weird' }] };
  const r = await go(stub({ data: { http: 200, body }, error: null }), 'GET', '/calendar', null, false, 'from=2026-11-30&to=2027-01-10');
  assert.equal(r.status, 200);
  assert.deepEqual(r.body.shift.map((n) => [n.id, n.kind, n.day, n.state]), [[11, 'heads_up', '2026-12-06', 'open'], [12, 'unfinished', '2026-12-06', 'done_today']]);
  assert.equal(r.body.shift[0].pinned, true);
  assert.equal(r.body.shift[1].done_by, 'Rach');
  assert.equal(JSON.stringify(r.body.shift).includes('photo'), false);
  const old = await go(stub(RANGE), 'GET', '/calendar', null, false, 'from=2026-11-30&to=2027-01-10');
  assert.deepEqual(old.body.shift, []);
});
