// Staff pilots (v27): Edge routing/validation (pilots.ts) with a stubbed rpc. The database functions are the authority;
// these check that malformed requests never reach them, staff replies never carry costs, and lost writes are "uncertain".
import assert from 'node:assert/strict';
import { test } from 'node:test';
import * as pilots from '../supabase/functions/delivery-app/pilots.ts';
const { pilotRoute, parseQty } = pilots;

const OP = '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
const staff = async () => ['Fern', 'Rach'];
function rpcStub(reply) {
  const calls = [];
  const rpc = async (fn, args) => { calls.push({ fn, args }); return typeof reply === 'function' ? reply(fn, args) : reply; };
  return { rpc, calls };
}
const go = (rpc, method, path, body, owner = false) => pilotRoute(rpc, method, path, async () => body, staff, owner);
const CLAIM = { id: 4, source_id: 'S1', line_no: 2, supplier: 'Fresh Test', description: 'Apples', invoiced_qty: 4, kind: 'short',
  qty_received: 3, qty_affected: 1, status: 'reported', events: [{ action: 'report', by: 'Fern', at: '2026-12-06T00:00:00Z', extra: 'x' }],
  unit_price_ex_gst: 30, affected_value_ex_gst: 30, raw: { secret: 1 } };
const REPORT = { op_id: OP, by: 'Fern', source_id: 'S1', line_no: 2, kind: 'short', qty_received: 3, qty_affected: 1, note: ' box missing ' };

test('other paths are not handled', async () => {
  const { rpc, calls } = rpcStub({ data: null, error: null });
  for (const p of ['/shifts', '/claims/abc', '/claims/1/x', '/order-requests']) assert.equal(await go(rpc, 'GET', p), null);
  assert.equal(calls.length, 0);
});

test('shift: allowlisted reply, no unlisted fields', async () => {
  const { rpc, calls } = rpcStub({ data: { today: '2026-12-06', counts_open: [{ task_id: 1, description: 'Kale', unit_price: 9 }],
    low_on_order: [{ id: 3, name: 'Milk', status: 'on_order', op_body: { x: 1 } }], tags_done_today: 2, labels_ready: [], secret: 1 }, error: null });
  const r = await go(rpc, 'GET', '/shift');
  assert.equal(r.status, 200);
  assert.equal(calls[0].fn, 'shift_label_board');
  assert.deepEqual(r.body.counts_open, [{ task_id: 1, source_id: null, supplier: null, invoice_date: null, description: 'Kale' }]);
  assert.equal(r.body.low_on_order[0].name, 'Milk');
  assert.ok(!('op_body' in r.body.low_on_order[0]));
  assert.ok(!('secret' in r.body));
  assert.equal(r.body.tags_done_today, 2);
  assert.deepEqual(r.body.low_open, []);
});
test('shift: database error is a 500 without its message; POST refused', async () => {
  const r = await go(rpcStub({ data: null, error: { message: 'relation x' } }).rpc, 'GET', '/shift');
  assert.equal(r.status, 500);
  assert.doesNotMatch(JSON.stringify(r.body), /relation/);
  assert.equal((await go(rpcStub({}).rpc, 'POST', '/shift', {})).status, 405);
});

test('claims list: staff never get costs; owner does', async () => {
  const data = { pilot: { from: '2026-12-05', to: '2026-12-18', open: true }, claims: [CLAIM] };
  const s = await go(rpcStub({ data, error: null }).rpc, 'GET', '/claims');
  assert.equal(s.status, 200);
  assert.deepEqual(s.body.staff, ['Fern', 'Rach']);
  assert.equal(s.body.pilot.open, true);
  assert.ok(!('unit_price_ex_gst' in s.body.claims[0]) && !('affected_value_ex_gst' in s.body.claims[0]) && !('raw' in s.body.claims[0]));
  assert.ok(!('extra' in s.body.claims[0].events[0]));
  const { rpc, calls } = rpcStub({ data, error: null });
  const o = await go(rpc, 'GET', '/claims', null, true);
  assert.equal(calls[0].args.p_owner, true);
  assert.equal(o.body.claims[0].affected_value_ex_gst, 30);
});

test('report: valid body goes to claim_report with trimmed note and numbers', async () => {
  const { rpc, calls } = rpcStub({ data: { http: 200, body: { ok: true, claim: CLAIM } }, error: null });
  const r = await go(rpc, 'POST', '/claims', REPORT);
  assert.equal(r.status, 200);
  assert.deepEqual(calls[0], { fn: 'claim_report', args: { p_op_id: OP, p_source_id: 'S1', p_line_no: 2, p_kind: 'short',
    p_qty_received: 3, p_qty_affected: 1, p_note: 'box missing', p_by: 'Fern', p_owner: false } });
  assert.ok(!('affected_value_ex_gst' in r.body.claim), 'staff reply stripped even if the database sent a cost');
});
test('report: malformed requests never reach the database', async () => {
  const bad = [
    [{ ...REPORT, op_id: 'x' }, /op_id/], [{ ...REPORT, by: 'Stranger' }, /name/], [{ ...REPORT, by: 'Josh' }, /name/],
    [{ ...REPORT, source_id: 'a b' }, /invoice line/], [{ ...REPORT, line_no: '2' }, /invoice line/], [{ ...REPORT, line_no: 0 }, /invoice line/],
    [{ ...REPORT, kind: 'lost' }, /short or damaged/], [{ ...REPORT, qty_received: '' }, /arrived/], [{ ...REPORT, qty_received: -1 }, /arrived/],
    [{ ...REPORT, qty_affected: 0 }, /missing/], [{ ...REPORT, kind: 'damaged', qty_affected: 'x' }, /damaged/], [{ ...REPORT, qty_received: 1001 }, /arrived/],
    [{ ...REPORT, note: 'x'.repeat(5000) }, /Too much/], [null, /Bad request/], [[1], /Bad request/],
  ];
  for (const [b, re] of bad) {
    const { rpc, calls } = rpcStub({ data: null, error: null });
    const r = await go(rpc, 'POST', '/claims', b);
    assert.equal(r.status, 400, JSON.stringify(b).slice(0, 80));
    assert.match(r.body.error, re);
    assert.equal(calls.length, 0);
  }
});
test('report: owner may report as Josh (blank name means Josh)', async () => {
  const { rpc, calls } = rpcStub({ data: { http: 200, body: { ok: true, claim: CLAIM } }, error: null });
  await go(rpc, 'POST', '/claims', { ...REPORT, by: '' }, true);
  assert.equal(calls[0].args.p_by, 'Josh');
  assert.equal(calls[0].args.p_owner, true);
});
test('report: a lost write is uncertain (503), never success', async () => {
  for (const rpc of [rpcStub({ data: null, error: { message: 'timeout' } }).rpc, async () => { throw new Error('reset'); }]) {
    const r = await go(rpc, 'POST', '/claims', REPORT);
    assert.equal(r.status, 503);
    assert.equal(r.body.code, 'uncertain');
    assert.equal(r.body.ok, false);
  }
});
test('report: database answers keep their status; unknown http is 500; replay flag passes', async () => {
  const r409 = await go(rpcStub({ data: { http: 409, body: { ok: false, code: 'pilot_closed', error: 'Short and damaged claims can be reported from 5 to 18 December.' } }, error: null }).rpc, 'POST', '/claims', REPORT);
  assert.equal(r409.status, 409);
  assert.equal(r409.body.code, 'pilot_closed');
  const r = await go(rpcStub({ data: { http: 200, body: { ok: true, replayed: true, claim: CLAIM } }, error: null }).rpc, 'POST', '/claims', REPORT);
  assert.equal(r.body.replayed, true);
  const weird = await go(rpcStub({ data: { http: 302, body: {} }, error: null }).rpc, 'POST', '/claims', REPORT);
  assert.equal(weird.status, 500);
  const notOk = await go(rpcStub({ data: { http: 200, body: { ok: 'yes' } }, error: null }).rpc, 'POST', '/claims', REPORT);
  assert.equal(notOk.body.ok, false, 'only ok === true is ok');
});

test('update: staff may add a note only', async () => {
  const { rpc, calls } = rpcStub({ data: { http: 200, body: { ok: true, claim: CLAIM } }, error: null });
  const r = await go(rpc, 'POST', '/claims/4', { op_id: OP, by: 'Rach', action: 'note', note: 'photo taken' });
  assert.equal(r.status, 200);
  assert.deepEqual(calls[0].args, { p_op_id: OP, p_id: 4, p_action: 'note', p_note: 'photo taken', p_by: 'Rach', p_owner: false });
  for (const action of ['replacement_due', 'credit_received', 'closed']) {
    const s = rpcStub({});
    const x = await go(s.rpc, 'POST', '/claims/4', { op_id: OP, by: 'Rach', action, note: 'n' });
    assert.equal(x.status, 403);
    assert.equal(s.calls.length, 0);
  }
});
test('update: close needs evidence; owner close goes through', async () => {
  const s = rpcStub({});
  const r = await go(s.rpc, 'POST', '/claims/4', { op_id: OP, action: 'closed', note: '  ' }, true);
  assert.equal(r.status, 400);
  assert.match(r.body.error, /evidence/);
  assert.equal(s.calls.length, 0);
  const { rpc, calls } = rpcStub({ data: { http: 200, body: { ok: true, claim: { ...CLAIM, status: 'closed' } } }, error: null });
  const ok = await go(rpc, 'POST', '/claims/4', { op_id: OP, action: 'closed', note: 'CN-9' }, true);
  assert.equal(ok.status, 200);
  assert.equal(calls[0].args.p_by, 'Josh');
  assert.equal(ok.body.claim.affected_value_ex_gst, 30);
  const bad = await go(rpcStub({}).rpc, 'POST', '/claims/4', { op_id: OP, action: 'delete' }, true);
  assert.equal(bad.status, 400);
});

test('bread helper removed (v28): no owner route, no bread export, pilot routes ignore the old path', async () => {
  assert.equal(pilots.pilotOwnerRoute, undefined);
  assert.equal(pilots.BREAD_SUPPLIER, undefined);
  const s = rpcStub({});
  assert.equal(await pilotRoute(s.rpc, 'GET', '/owner/bread-helper', async () => ({}), staff, true), null);
  assert.equal(s.calls.length, 0);
});

test('parseQty', () => {
  assert.equal(parseQty('2.5'), 2.5);
  assert.equal(parseQty(0), 0);
  for (const v of ['', ' ', null, undefined, -1, 1001, 'abc', NaN, Infinity, {}]) assert.equal(parseQty(v), null);
});

test('shift labels reject malformed input, stale state and uncertain saves',async()=>{
 const {rpc,calls}=rpcStub({data:{ok:true,secret:true},error:null});
 const b={receipt_id:OP,revision:0,printed:true};
 for(const bad of [{revision:-1},{revision:null},{receipt_id:"bad"},{printed:1}]){
   assert.equal((await go(rpc,"POST","/shift/label",{...b,...bad})).status,400);
 }
 assert.equal(calls.length,0);
 assert.deepEqual((await go(rpc,"POST","/shift/label",b)).body,{ok:true});
 assert.deepEqual(calls[0],{fn:"shift_label_set",args:{p_receipt:OP,p_revision:0,p_printed:true}});
 assert.equal((await go(rpcStub({data:{ok:false}}).rpc,"POST","/shift/label",b)).status,409);
 assert.equal((await go(rpcStub({error:{message:"error"}}).rpc,"POST","/shift/label",b)).status,503);
});

test('shift v47: label `square` passes only allowlisted fields, and a price only for "ok" (15 Dec 2026)', async () => {
  const sq = [
    { state: 'ok', item: 'Cos Lettuce', variation: 'Baby (Organic)', price: 4.5, per: 'per kg', variation_id: 'X', cost: 2.5 },
    { state: 'ok', item: 'Free', variation: null, price: 0, per: 'each' },
    { state: 'archived', item: 'Old Jam', variation: 'Large', price: 8, per: 'each' },
    { state: 'no_price', item: 'Herbs', variation: null, price: 3 },
    { state: 'not_linked', item: 'leak', price: 9 },
    { state: 'weird', item: 'x', price: 1 },
    { state: 'ok', item: 'Mug', variation: 'Blue', price: '15', per: 'per box' },
    'junk',
  ];
  const { rpc } = rpcStub({ data: { labels_ready: [{ receipt_id: 'r', kind: 'count', revision: 0, square: sq }],
    labels_printed: [{ receipt_id: 'p', kind: 'count', revision: 1 }] }, error: null });
  const r = await go(rpc, 'GET', '/shift');
  assert.deepEqual(r.body.labels_ready[0].square, [
    { state: 'ok', item: 'Cos Lettuce', variation: 'Baby (Organic)', price: 4.5, per: 'per kg' },
    { state: 'no_price', item: 'Free', variation: null },
    { state: 'archived', item: 'Old Jam', variation: 'Large' },
    { state: 'no_price', item: 'Herbs', variation: null },
    { state: 'not_linked' },
    { state: 'not_found' },
    { state: 'ok', item: 'Mug', variation: 'Blue', price: 15, per: null }]);
  assert.equal(r.body.labels_ready[0].revision, 0);
  assert.ok(!('square' in r.body.labels_printed[0]), 'older database: field stays absent');
});

test('shift v47: stale state, printed_at, the 150-line limit, and a check_required refusal (15 Dec 2026)', async () => {
  const many = Array.from({ length: 160 }, (_, i) => ({ state: 'ok', item: 'L' + i, price: 2 }));
  const { rpc } = rpcStub({ data: { labels_ready: [{ receipt_id: 'r', kind: 'photo', revision: 0,
      square: [{ state: 'stale', item: 'Old Sync Honey', variation: 'Jar', price: 11, per: 'each' }] },
    { receipt_id: 'big', kind: 'photo', revision: 0, square: many }],
    labels_printed: [{ receipt_id: 'p', kind: 'count', revision: 1, printed_at: '2026-12-15T09:00:00Z', square: [] }] }, error: null });
  const r = await go(rpc, 'GET', '/shift');
  assert.deepEqual(r.body.labels_ready[0].square, [{ state: 'stale', item: 'Old Sync Honey', variation: 'Jar' }]);
  assert.equal(r.body.labels_ready[1].square.length, 150);
  assert.equal(r.body.labels_printed[0].printed_at, '2026-12-15T09:00:00Z');
  const refused = rpcStub({ data: { ok: false, reason: 'check_required' }, error: null });
  const u = '11111111-1111-4111-8111-111111111111';
  const x = await go(refused.rpc, 'POST', '/shift/label', { receipt_id: u, printed: true, revision: 0 });
  assert.equal(x.status, 409);
  assert.equal(x.body.check_required, true);
  const stale = rpcStub({ data: { ok: false }, error: null });
  const y = await go(stale.rpc, 'POST', '/shift/label', { receipt_id: u, printed: false, revision: 0 });
  assert.equal(y.status, 409);
  assert.ok(!y.body.check_required);
});
