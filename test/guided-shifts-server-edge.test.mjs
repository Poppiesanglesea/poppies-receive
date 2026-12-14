// Guided shifts, server half (v42, 14 Dec 2026): POST /notes/:id/check, checked_today on notes, owner_only on a staff
// Done of an "Ask Josh: " question, and GET /product-history/:id. Stubbed rpc; the database rules are covered by
// db/tests/run_guided_shifts_server_local.sh.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { noteRoute, shapeNote } from '../supabase/functions/delivery-app/notes.ts';
import { productHistoryRoute, shapeHistory, agedJobsRoute } from '../supabase/functions/delivery-app/recent.ts';

const OP = '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
const staff = async () => ['Fern', 'Rach'];
const store = { upload: async () => ({ error: null }), sign: async () => ({}) };
function rpcStub(reply) { const calls = []; return { calls, rpc: async (fn, args) => { calls.push({ fn, args }); return reply; } }; }
const go = (s, method, path, body, owner = false) => noteRoute(s.rpc, store, method, path, async () => body, staff, owner);
const NOTE = { id: 3, kind: 'use_soon', department: 'Grocer', body: '', use_by: '2026-12-15', item: 'Yoghurt', created_by: 'Fern',
  created_at: '2026-12-14T00:00:00Z', state: 'open', checked_today: { by: 'Rach', at: '2026-12-14T10:00:00Z', text: '2 left', extra: 'x' } };

test('check: needs a name and an op_id; passes text, owner flag and op to the database', async () => {
  const s = rpcStub({ data: { http: 200, body: { ok: true, note: NOTE } }, error: null });
  assert.equal((await go(s, 'POST', '/notes/3/check', { by: 'Nobody', op_id: OP })).status, 400);
  assert.equal((await go(s, 'POST', '/notes/3/check', { by: 'Fern' })).status, 400);
  assert.equal((await go(s, 'POST', '/notes/3/check', { by: 'Fern', op_id: OP, body: 5 })).status, 400);
  assert.equal((await go(s, 'POST', '/notes/3/check', { by: 'Fern', op_id: OP, body: 'x'.repeat(201) })).status, 400);
  assert.equal(s.calls.length, 0);
  const r = await go(s, 'POST', '/notes/3/check', { by: 'Fern', op_id: OP.toUpperCase(), body: '  2 left  ' });
  assert.equal(r.status, 200);
  assert.deepEqual(s.calls[0], { fn: 'shift_note_check', args: { p_id: 3, p_by: 'Fern', p_body: '2 left', p_op: OP, p_owner: false } });
  assert.deepEqual(r.body.note.checked_today, { by: 'Rach', at: '2026-12-14T10:00:00Z', text: '2 left' });
  assert.equal((await go(s, 'GET', '/notes/3/check')).status, 405);
});
test('check: a second iPad is told already_checked; a lost reply is uncertain (retry with the same op_id)', async () => {
  const s = rpcStub({ data: { http: 200, body: { ok: true, already_checked: true, note: NOTE } }, error: null });
  assert.equal((await go(s, 'POST', '/notes/3/check', { by: 'Rach', op_id: OP })).body.already_checked, true);
  const lost = rpcStub({ data: null, error: { message: 'timeout' } });
  const r = await go(lost, 'POST', '/notes/3/check', { by: 'Rach', op_id: OP });
  assert.equal(r.status, 503); assert.equal(r.body.code, 'uncertain');
});
test('done: the database refusal of a staff Done on a question reaches the page as 403 owner_only', async () => {
  const s = rpcStub({ data: { http: 403, body: { ok: false, code: 'owner_only', error: 'Only Josh can close a question. Leave it open for him.' } }, error: null });
  const r = await go(s, 'POST', '/notes/9/done', { by: 'Fern' });
  assert.equal(r.status, 403); assert.equal(r.body.code, 'owner_only'); assert.match(r.body.error, /Only Josh/);
  assert.equal(s.calls[0].args.p_owner, false);
});
test('notes without a check carry checked_today null', () => {
  assert.equal(shapeNote({ ...NOTE, checked_today: null }, {}).checked_today, null);
  assert.equal(shapeNote({ id: 1, kind: 'heads_up' }, {}).checked_today, null);
});

const HIST = { stock_item_id: 900, name: 'Carrots (Organic)', department: 'Grocer', since: '2026-09-15', owner: true, open_jobs: 1,
  deliveries: [{ source_id: 'a', supplier: 'Biodynamic', invoice_number: '1001', invoice_date: '2026-12-04', description: 'Carrots 10KG',
                 qty: 2, unit: 'Box', unit_price_ex_gst: 30, line_total_ex_gst: 60, raw: { secret: 1 } }],
  shelf_changes: [{ at: '2026-12-04T00:00:00Z', old: '4.5', new: '4.95', per: 'per kg', status: 'done', done_by: 'Fern', cogs_now: 60 }] };
test('product history: GET only, numeric id, one rpc with the owner flag', async () => {
  const s = rpcStub({ data: HIST, error: null });
  assert.equal(await productHistoryRoute(s.rpc, 'GET', '/product-history/abc', false), null);
  assert.equal(await productHistoryRoute(s.rpc, 'GET', '/product-history', false), null);
  assert.equal((await productHistoryRoute(s.rpc, 'POST', '/product-history/900', false)).status, 405);
  const r = await productHistoryRoute(s.rpc, 'GET', '/product-history/900', false);
  assert.equal(r.status, 200);
  assert.deepEqual(s.calls, [{ fn: 'delivery_product_history', args: { p_stock_item_id: 900, p_owner: false } }]);
});
test('product history: staff never get costs even if the database sent them; no raw or unlisted fields', () => {
  const staffBody = shapeHistory(HIST, false), ownerBody = shapeHistory(HIST, true);
  assert.equal('unit_price_ex_gst' in staffBody.deliveries[0], false);
  assert.equal('line_total_ex_gst' in staffBody.deliveries[0], false);
  assert.equal(ownerBody.deliveries[0].unit_price_ex_gst, 30);
  assert.equal('raw' in ownerBody.deliveries[0], false);
  assert.equal('cogs_now' in staffBody.shelf_changes[0], false);
  assert.equal(staffBody.shelf_changes[0].new, 4.95);
  assert.equal(staffBody.owner, false);
});
test('product history: unknown item 404, database error 500 without its message', async () => {
  assert.equal((await productHistoryRoute(rpcStub({ data: null, error: null }).rpc, 'GET', '/product-history/1', false)).status, 404);
  const r = await productHistoryRoute(rpcStub({ data: null, error: { message: 'relation secret' } }).rpc, 'GET', '/product-history/1', false);
  assert.equal(r.status, 500); assert.doesNotMatch(JSON.stringify(r.body), /secret/);
});
test('aged jobs: owner only, GET only, days 0-30 (default 4), allowlisted, holds dropped, no DB message', async () => {
  const P = (q = '') => new URLSearchParams(q);
  const s = rpcStub({ data: { days: 4, total: 2, jobs: [
    { id: 8, kind: 'count', supplier: 'Biodynamic', invoice_number: '1035493', invoice_date: '2026-11-26', name: 'Boc Choi', age_days: 18, cogs_now: 9 },
    { id: 9, kind: 'hold', name: 'Pana', age_days: 11 }] }, error: null });
  assert.equal((await agedJobsRoute(s.rpc, 'GET', '/owner/aged-jobs', P(), false)).status, 403);
  assert.equal((await agedJobsRoute(s.rpc, 'POST', '/owner/aged-jobs', P(), true)).status, 405);
  assert.equal((await agedJobsRoute(s.rpc, 'GET', '/owner/aged-jobs', P('days=31'), true)).status, 400);
  assert.equal((await agedJobsRoute(s.rpc, 'GET', '/owner/aged-jobs', P('days=1.5'), true)).status, 400);
  assert.equal(s.calls.length, 0);
  assert.equal(await agedJobsRoute(s.rpc, 'GET', '/owner/other', P(), true), null);
  const r = await agedJobsRoute(s.rpc, 'GET', '/owner/aged-jobs', P(), true);
  assert.deepEqual(s.calls[0], { fn: 'delivery_aged_jobs', args: { p_days: 4 } });
  assert.equal(r.status, 200);
  assert.equal(r.body.jobs.length, 1);
  assert.equal(r.body.jobs[0].name, 'Boc Choi');
  assert.equal('cogs_now' in r.body.jobs[0], false);
  await agedJobsRoute(s.rpc, 'GET', '/owner/aged-jobs', P('days=2'), true);
  assert.deepEqual(s.calls[1].args, { p_days: 2 });
  const e = rpcStub({ data: null, error: { message: 'relation secret does not exist' } });
  const er = await agedJobsRoute(e.rpc, 'GET', '/owner/aged-jobs', P(), true);
  assert.equal(er.status, 503);
  assert.equal(JSON.stringify(er.body).includes('secret'), false);
});

import { deliveryCards } from '../supabase/functions/delivery-app/cards.ts';
const CARDS = [{ source_id: 'a', open: 4, tasks: [
  { id: 1, kind: 'tag', status: 'open' }, { id: 2, kind: 'count', status: 'open' }, { id: 3, kind: 'hold', status: 'open', info: { cogs_now: 9 } },
  { id: 4, kind: 'noprice', status: 'open' }, { id: 5, kind: 'tag', status: 'done' }] }, { source_id: 'b', open: 0, tasks: [] }];
test('delivery cards: staff never get holds/noprice and their open count leaves them out', () => {
  const s = deliveryCards(CARDS, { 1: 3, 2: 0, 3: 9 }, false);
  assert.deepEqual(s[0].tasks.map(t => t.id), [1, 2, 5]);
  assert.equal(s[0].open, 2);
  assert.equal(JSON.stringify(s).includes('cogs_now'), false);
  assert.equal(s[0].tasks[0].age_days, 3);
  assert.equal(s[0].tasks[1].age_days, 0);
  assert.equal('age_days' in s[0].tasks[2], false); // done job
  assert.deepEqual(s[1], { source_id: 'b', open: 0, tasks: [] });
});
test('delivery cards: owner keeps every job and the original count; missing ages leave jobs as they were', () => {
  const o = deliveryCards(CARDS, null, true);
  assert.equal(o[0].tasks.length, 5);
  assert.equal(o[0].open, 4);
  assert.equal('age_days' in o[0].tasks[0], false);
  assert.equal(deliveryCards(CARDS, { 1: -1, 2: '3' }, false)[0].tasks.some(t => 'age_days' in t), false);
  assert.deepEqual(deliveryCards(null, null, false), []);
  assert.equal(CARDS[0].tasks.length, 5); // input untouched
});
