// Notes for next shift (v29): Edge routing/validation (notes.ts) with a stubbed rpc and storage. The database functions
// are the authority (db/tests/shift_notes_test.sql covers the clearing rules); these check that malformed requests never
// reach them, the photo is stored under the op_id, replies never carry a storage path, history is owner-only, and lost
// writes are "uncertain".
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { shapeNote, noteRoute, photoBytes, NOTE_ROUTE } from '../supabase/functions/delivery-app/notes.ts';

const OP = '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
const JPEG = 'data:image/jpeg;base64,' + Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 4]).toString('base64');
const staff = async () => ['Fern', 'Rach'];
function stub(reply, { upload = { error: null }, links = null } = {}) {
  const calls = [], uploads = [], signs = [];
  const rpc = async (fn, args) => { calls.push({ fn, args }); return typeof reply === 'function' ? reply(fn, args) : reply; };
  const store = {
    upload: async (path, bytes) => { uploads.push({ path, bytes }); return typeof upload === 'function' ? upload(path) : upload; },
    sign: async (paths) => { signs.push(paths); return links ?? Object.fromEntries(paths.map(p => [p, 'https://signed.example/' + p + '?token=t'])); },
  };
  return { rpc, store, calls, uploads, signs };
}
const go = (s, method, path, body, owner = false) => noteRoute(s.rpc, s.store, method, path, async () => body, staff, owner);
const NOTE = { id: 3, kind: 'use_soon', department: 'Cafe', body: 'Open milk', use_by: '2026-12-06', item: 'Milk 2L', qty: 2,
  photo_path: `notes/${OP}.jpg`, created_by: 'Fern', created_at: '2026-12-05T03:40:00Z', pinned: false, done_by: null, done_at: null,
  urgent: false, hide_from: '2026-12-07', state: 'open', stock_item_id: 9, op_body: { secret: 1 } };
const ADD = { op_id: OP, by: 'Fern', kind: 'use_soon', department: 'Cafe', body: '  Open milk  ', use_by: '2026-12-06', stock_item_id: 9, qty: '2' };
const added = { data: { http: 200, body: { ok: true, note: NOTE } }, error: null };

test('routes: only /notes paths', async () => {
  const s = stub(added);
  for (const p of ['/note', '/notes/x', '/notes/1', '/notes/1/delete', '/notes/history/1', '/notesx']) assert.equal(await go(s, 'GET', p), null);
  assert.equal(s.calls.length, 0);
  assert.ok(NOTE_ROUTE.test('/notes/12/done') && NOTE_ROUTE.test('/notes/12/pin') && NOTE_ROUTE.test('/notes/history'));
});

test('GET /notes: allowlisted notes with signed photo links, staff names, no storage path', async () => {
  const s = stub({ data: { today: '2026-12-05', open: [NOTE, { ...NOTE, id: 4, photo_path: null }], done_today: [{ ...NOTE, id: 5, state: 'done_today', done_by: 'Rach' }], x: 1 }, error: null });
  const r = await go(s, 'GET', '/notes');
  assert.equal(r.status, 200);
  assert.equal(s.calls[0].fn, 'shift_notes_list');
  assert.deepEqual(r.body.staff, ['Fern', 'Rach']);
  assert.equal(r.body.open.length, 2);
  assert.equal(r.body.open[0].photo_url, `https://signed.example/notes/${OP}.jpg?token=t`);
  assert.equal(r.body.open[1].photo_url, null);
  assert.equal(r.body.open[1].has_photo, false);
  assert.equal(r.body.done_today[0].done_by, 'Rach');
  assert.deepEqual(s.signs, [[`notes/${OP}.jpg`]], 'one signing call, duplicate paths merged');
  const raw = JSON.stringify(r.body);
  assert.equal(r.body.open[0].stock_item_id,9);
  assert.ok(!raw.includes('"photo_path"') && !raw.includes('op_body'));
});

test('GET /notes: signing fails -> notes still load without thumbnails; database error -> 500 without its message', async () => {
  const s = stub({ data: { today: '2026-12-05', open: [NOTE], done_today: [] }, error: null });
  s.store.sign = async () => { throw new Error('storage down'); };
  const r = await go(s, 'GET', '/notes');
  assert.equal(r.status, 200);
  assert.equal(r.body.open[0].photo_url, null);
  assert.equal(r.body.open[0].has_photo, true);
  const e = await go(stub({ data: null, error: { message: 'relation missing' } }), 'GET', '/notes');
  assert.equal(e.status, 500);
  assert.ok(!JSON.stringify(e.body).includes('relation'));
});

test('GET /notes/history: owner only', async () => {
  const s = stub({ data: { today: '2026-12-20', from: '2026-11-20', notes: [{ ...NOTE, state: 'expired' }] }, error: null });
  const staffR = await go(s, 'GET', '/notes/history', null, false);
  assert.equal(staffR.status, 403);
  assert.equal(s.calls.length, 0);
  const r = await go(s, 'GET', '/notes/history', null, true);
  assert.equal(r.status, 200);
  assert.equal(s.calls[0].fn, 'shift_notes_history');
  assert.equal(r.body.notes[0].state, 'expired');
  assert.equal(r.body.from, '2026-11-20');
  assert.equal((await go(s, 'POST', '/notes/history', {}, true)).status, 405);
});

test('POST /notes: add with item, qty and photo; photo stored under the op_id before the add', async () => {
  const s = stub(added);
  const r = await go(s, 'POST', '/notes', { ...ADD, photo: JPEG });
  assert.equal(r.status, 200);
  assert.equal(s.uploads[0].path, `notes/${OP}.jpg`);
  assert.deepEqual([...s.uploads[0].bytes.slice(0, 3)], [0xff, 0xd8, 0xff]);
  assert.deepEqual(s.calls[0], { fn: 'shift_note_add', args: { p_op_id: OP, p_kind: 'use_soon', p_department: 'Cafe', p_body: 'Open milk',
    p_use_by: '2026-12-06', p_stock_item_id: 9, p_item_text: null, p_qty: 2, p_photo_path: `notes/${OP}.jpg`, p_by: 'Fern', p_owner: false } });
  assert.equal(r.body.note.photo_url, `https://signed.example/notes/${OP}.jpg?token=t`);
});

test('POST /notes: retry finds the photo already stored and still adds (database replays)', async () => {
  const s = stub({ data: { http: 200, body: { ok: true, replayed: true, note: NOTE } }, error: null }, { upload: { error: { message: 'The resource already exists' }, exists: true } });
  const r = await go(s, 'POST', '/notes', { ...ADD, photo: JPEG });
  assert.equal(r.status, 200);
  assert.equal(r.body.replayed, true);
  assert.equal(s.calls.length, 1);
});

test('POST /notes: photo upload fails -> 503 retry, nothing added', async () => {
  const s = stub(added, { upload: { error: { message: 'boom' } } });
  const r = await go(s, 'POST', '/notes', { ...ADD, photo: JPEG });
  assert.equal(r.status, 503);
  assert.equal(r.body.code, 'photo_failed');
  assert.equal(s.calls.length, 0);
});

test('POST /notes: lost database reply is uncertain (503), thrown rpc too', async () => {
  const r = await go(stub({ data: null, error: { message: 'timeout' } }), 'POST', '/notes', ADD);
  assert.equal(r.status, 503);
  assert.equal(r.body.code, 'uncertain');
  const s = stub(added); s.rpc = async () => { throw new Error('socket'); };
  assert.equal((await go(s, 'POST', '/notes', ADD)).status, 503);
});

test('POST /notes: database refusals pass through with their code', async () => {
  const s = stub({ data: { http: 409, body: { ok: false, code: 'op_conflict', error: 'This was already sent with different details.' } }, error: null });
  const r = await go(s, 'POST', '/notes', ADD);
  assert.equal(r.status, 409);
  assert.equal(r.body.code, 'op_conflict');
  const w = await go(stub({ data: { http: 418, body: {} }, error: null }), 'POST', '/notes', ADD);
  assert.equal(w.status, 500);
});

test('POST /notes: validation stops bad requests before the database or storage', async () => {
  const cases = [
    [{ ...ADD, by: 'Nobody' }, 'Pick your name first.'],
    [{ ...ADD, by: 'Josh' }, 'Pick your name first.'],
    [{ ...ADD, op_id: 'nope' }, 'Missing op_id.'],
    [{ ...ADD, kind: 'other' }, /^Pick Use soon/],
    [{ ...ADD, department: 'Kitchen' }, 'Unknown department.'],
    [{ ...ADD, kind: 'heads_up', use_by: undefined, stock_item_id: undefined, qty: undefined, body: '   ' }, 'Type the note first.'],   // v32: Use soon text optional
    [{ ...ADD, body: 'a'.repeat(281) }, /280/],
    [{ ...ADD, use_by: '' }, 'Pick the use-by date.'],
    [{ ...ADD, use_by: '6/12/2026' }, 'Pick the use-by date.'],
    [{ ...ADD, stock_item_id: 1.5 }, 'Pick the item again.'],
    [{ ...ADD, item_text: 'Milk' }, 'Pick one item.'],
    [{ ...ADD, qty: 0 }, /^Quantity/],
    [{ ...ADD, qty: 'lots' }, /^Quantity/],
    [{ ...ADD, qty: 1001 }, /^Quantity/],
    [{ op_id: OP, by: 'Fern', kind: 'heads_up', body: 'x', use_by: '2026-12-06' }, /only for Use soon/],
    [{ op_id: OP, by: 'Fern', kind: 'unfinished', body: 'x', qty: 2 }, /only for Use soon/],
    [{ op_id: OP, by: 'Fern', kind: 'unfinished', body: 'x', item_text: 'Milk' }, /only for Use soon/],
    [{ ...ADD, photo: 'data:image/png;base64,iVBORw0KGgo=' }, /photo couldn't be read/],
    [{ ...ADD, photo: 'data:image/jpeg;base64,' + Buffer.from('not a jpeg').toString('base64') }, /photo couldn't be read/],
    [{ ...ADD, photo: 'data:image/jpeg;base64,' + Buffer.alloc(2 * 1024 * 1024 + 10, 0xff).toString('base64') }, /photo couldn't be read/],
  ];
  for (const [body, msg] of cases) {
    const s = stub(added);
    const r = await go(s, 'POST', '/notes', body);
    assert.equal(r.status, 400, JSON.stringify(body).slice(0, 80));
    if (msg instanceof RegExp) assert.match(r.body.error, msg); else assert.equal(r.body.error, msg);
    assert.equal(s.calls.length + s.uploads.length, 0, 'nothing reached the database or storage');
  }
  assert.equal((await go(stub(added), 'POST', '/notes', null)).status, 400);
  assert.equal((await go(stub(added), 'PUT', '/notes', ADD)).status, 405);
});

test('POST /notes: emoji count as one character; 280 allowed; heads-up without extras; Josh with the owner key', async () => {
  const s = stub(added);
  assert.equal((await go(s, 'POST', '/notes', { ...ADD, body: '🥛'.repeat(280) })).status, 200);
  const h = stub(added);
  assert.equal((await go(h, 'POST', '/notes', { op_id: OP, by: 'Rach', kind: 'heads_up', body: 'Till 2 sticky', department: '', use_by: '', qty: '' })).status, 200);
  assert.equal(h.calls[0].args.p_department, null);
  assert.equal(h.calls[0].args.p_use_by, null);
  const o = stub(added);
  assert.equal((await go(o, 'POST', '/notes', { op_id: OP, kind: 'unfinished', body: 'Bins' }, true)).status, 200);
  assert.equal(o.calls[0].args.p_by, 'Josh');
  assert.equal(o.calls[0].args.p_owner, true);
});

test('POST /notes/:id/done and /pin', async () => {
  const s = stub({ data: { http: 200, body: { ok: true, already_done: true, note: { ...NOTE, done_by: 'Rach', state: 'done_today' } } }, error: null });
  const r = await go(s, 'POST', '/notes/3/done', { by: 'Fern' });
  assert.equal(r.status, 200);
  assert.equal(r.body.already_done, true);
  assert.equal(r.body.note.done_by, 'Rach');
  assert.deepEqual(s.calls[0], { fn: 'shift_note_done', args: { p_id: 3, p_by: 'Fern', p_owner: false } });
  assert.equal((await go(stub(added), 'POST', '/notes/3/done', { by: 'Nobody' })).status, 400);
  const p = stub({ data: { http: 200, body: { ok: true, note: { ...NOTE, kind: 'heads_up', pinned: true } } }, error: null });
  const pr = await go(p, 'POST', '/notes/7/pin', { by: 'Rach', pinned: true });
  assert.equal(pr.status, 200);
  assert.deepEqual(p.calls[0], { fn: 'shift_note_pin', args: { p_id: 7, p_pinned: true, p_by: 'Rach', p_owner: false } });
  const bad = stub(added);
  assert.equal((await go(bad, 'POST', '/notes/7/pin', { by: 'Rach', pinned: 'yes' })).status, 400);
  assert.equal(bad.calls.length, 0);
  assert.equal((await go(stub(added), 'GET', '/notes/7/done')).status, 405);
  assert.equal((await go(stub({ data: null, error: { message: 'x' } }), 'POST', '/notes/7/done', { by: 'Fern' })).status, 503);
  const nf = await go(stub({ data: { http: 404, body: { ok: false, code: 'not_found', error: 'Note not found.' } }, error: null }), 'POST', '/notes/9/done', { by: 'Fern' });
  assert.equal(nf.status, 404);
});

test('photoBytes: JPEG data URL or bare base64 only', () => {
  assert.ok(photoBytes(JPEG));
  assert.ok(photoBytes(JPEG.split(',')[1]));
  assert.equal(photoBytes('data:image/jpeg;base64,!!!'), null);
  assert.equal(photoBytes(42), null);
});
test('only open linked use-by notes pass a positive numeric product ID to staff',()=>{
  assert.equal(shapeNote(NOTE,{}).stock_item_id,9);
  for(const patch of [{kind:'heads_up'},{state:'done_today'},{state:'removed'},{state:'expired'},...['9',0,-1,1.5,null,2**53].map(stock_item_id=>({stock_item_id}))]){
    assert.ok(!('stock_item_id' in shapeNote({...NOTE,...patch},{})));
  }
});
