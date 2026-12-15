// Supplier ordering v1: Edge routing/validation (ordering.ts) with a stubbed rpc. Auth (device vs owner key, 503 on
// config failure) is whoFromHeaders in auth.ts (test/auth.test.mjs); the owner router also refuses without the owner flag.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { orderOwnerRoute, orderRoute, validDate, melbourneDate } from '../supabase/functions/delivery-app/ordering.ts';
import { ConfigUnavailable } from '../supabase/functions/delivery-app/auth.ts';

const OP = '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
const staff = async () => ['Fern', 'Rach'];
function rpcStub(reply) {
  const calls = [];
  const rpc = async (fn, args) => { calls.push({ fn, args }); return typeof reply === 'function' ? reply(fn, args) : reply; };
  return { rpc, calls };
}
const go = (rpc, method, path, body, owner = false, staffFn = staff) =>
  orderRoute(rpc, method, path.split('?')[0], new URL('https://x/delivery-app' + path), async () => body, staffFn, owner);
const own = (rpc, method, path, body, owner = true, now) =>
  orderOwnerRoute(rpc, method, path.split('?')[0], new URL('https://x/delivery-app' + path), async () => body, owner, now);

test('other paths are not handled', async () => {
  const { rpc } = rpcStub({ data: null, error: null });
  assert.equal(await go(rpc, 'GET', '/retail-lines'), null);
  assert.equal(await go(rpc, 'GET', '/order-requests/5'), null);
  assert.equal(await own(rpc, 'GET', '/owner/needs'), null);
  assert.equal(await own(rpc, 'POST', '/owner/order-requests/abc/status', {}), null);
});

// ---------- staff: POST /order-requests
test('add: a picked product is sent with the op_id and name split out', async () => {
  const request = { id: 9, stock_item_id: 17, status: 'open' };
  const { rpc, calls } = rpcStub({ data: { http: 200, body: { ok: true, request } }, error: null });
  const out = await go(rpc, 'POST', '/order-requests', { op_id: OP.toUpperCase(), by: 'Fern', stock_item_id: 17, qty_hint: '2 left', note: '' });
  assert.equal(out.status, 200);
  assert.deepEqual(out.body.request, request);
  assert.deepEqual(calls[0], { fn: 'order_request_add', args: { p_body: { stock_item_id: 17, qty_hint: '2 left' }, p_op_id: OP, p_by: 'Fern' } });
});

test('add: "not listed" free text, department and supplier pass through', async () => {
  const { rpc, calls } = rpcStub({ data: { http: 200, body: { ok: true, request: { id: 1 } } }, error: null });
  await go(rpc, 'POST', '/order-requests', { op_id: OP, by: 'Rach', free_text: '  Paper bags ', department: 'Grocer', supplier: 'Supplier A' });
  assert.deepEqual(calls[0].args.p_body, { free_text: 'Paper bags', department: 'Grocer', supplier: 'Supplier A' });
});

test('add: validation happens before any database call', async () => {
  const cases = [
    [{ by: 'Fern', stock_item_id: 1 }, 'Missing op_id.'],
    [{ op_id: 'nope', by: 'Fern', stock_item_id: 1 }, 'Missing op_id.'],
    [{ op_id: OP, by: 'Nobody', stock_item_id: 1 }, 'Pick your name first.'],
    [{ op_id: OP, stock_item_id: 1 }, 'Pick your name first.'],
    [{ op_id: OP, by: 'Fern' }, 'Pick the product, or type what is running low.'],
    [{ op_id: OP, by: 'Fern', free_text: '   ' }, 'Pick the product, or type what is running low.'],
    [{ op_id: OP, by: 'Fern', stock_item_id: 1, free_text: 'x' }, 'Pick the product or type it, not both.'],
    [{ op_id: OP, by: 'Fern', stock_item_id: 1.5 }, 'Pick the product.'],
    [{ op_id: OP, by: 'Fern', stock_item_id: '17' }, 'Pick the product.'],
    [{ op_id: OP, by: 'Fern', stock_item_id: 0 }, 'Pick the product.'],
    [{ op_id: OP, by: 'Fern', free_text: 'x', note: 'y'.repeat(5000) }, 'Too much text.'],
  ];
  for (const [body, msg] of cases) {
    const { rpc, calls } = rpcStub({ data: { http: 200, body: { ok: true } }, error: null });
    const out = await go(rpc, 'POST', '/order-requests', body);
    assert.equal(out.status, 400, JSON.stringify(body));
    assert.equal(out.body.code, 'invalid');
    assert.equal(out.body.error, msg);
    assert.equal(calls.length, 0);
  }
  const { rpc, calls } = rpcStub({ data: null, error: null });
  assert.equal((await go(rpc, 'POST', '/order-requests', [1])).status, 400);
  assert.equal((await go(rpc, 'POST', '/order-requests', null)).status, 400);
  assert.equal(calls.length, 0);
});

test('add: already on the list comes back as 200 with already_listed and the existing request', async () => {
  const request = { id: 4, requested_by: 'Rach', status: 'open' };
  const { rpc } = rpcStub({ data: { http: 200, body: { ok: true, already_listed: true, request } }, error: null });
  const out = await go(rpc, 'POST', '/order-requests', { op_id: OP, by: 'Fern', stock_item_id: 3 });
  assert.equal(out.status, 200);
  assert.equal(out.body.already_listed, true);
  assert.equal(out.body.request.requested_by, 'Rach');
});

test('add: database codes are kept (404 inactive product, 409 op_conflict); other http becomes 500', async () => {
  let { rpc } = rpcStub({ data: { http: 404, body: { ok: false, code: 'not_found' } }, error: null });
  assert.equal((await go(rpc, 'POST', '/order-requests', { op_id: OP, by: 'Fern', stock_item_id: 3 })).status, 404);
  ({ rpc } = rpcStub({ data: { http: 409, body: { ok: false, code: 'op_conflict' } }, error: null }));
  const c = await go(rpc, 'POST', '/order-requests', { op_id: OP, by: 'Fern', stock_item_id: 3 });
  assert.equal(c.status, 409); assert.equal(c.body.code, 'op_conflict');
  ({ rpc } = rpcStub({ data: { http: 302, body: {} }, error: null }));
  assert.equal((await go(rpc, 'POST', '/order-requests', { op_id: OP, by: 'Fern', stock_item_id: 3 })).status, 500);
});

test('add: a lost reply is uncertain (503) and a retry with the same op_id replays', async () => {
  let n = 0;
  const { rpc, calls } = rpcStub(() => (++n === 1 ? { data: null, error: { message: 'timeout' } }
    : { data: { http: 200, body: { ok: true, replayed: true, request: { id: 7 } } }, error: null }));
  const body = { op_id: OP, by: 'Fern', stock_item_id: 3, qty_hint: 'none' };
  const first = await go(rpc, 'POST', '/order-requests', body);
  assert.equal(first.status, 503);
  assert.equal(first.body.code, 'uncertain');
  assert.match(first.body.error, /won't be saved twice/);
  const second = await go(rpc, 'POST', '/order-requests', body);
  assert.equal(second.status, 200);
  assert.equal(second.body.replayed, true);
  assert.deepEqual(calls[0].args, calls[1].args);
  const thrown = await go(async () => { throw new TypeError('fetch failed'); }, 'POST', '/order-requests', body);
  assert.equal(thrown.status, 503);
});

test('add: a config failure reading staff names propagates (index.ts turns it into 503)', async () => {
  const { rpc, calls } = rpcStub({ data: null, error: null });
  const broken = async () => { throw new ConfigUnavailable('delivery_staff_names'); };
  await assert.rejects(go(rpc, 'POST', '/order-requests', { op_id: OP, by: 'Fern', stock_item_id: 1 }, false, broken), ConfigUnavailable);
  await assert.rejects(go(rpc, 'GET', '/order-requests', null, false, broken), ConfigUnavailable);
  assert.equal(calls.filter(c => c.fn === 'order_request_add').length, 0);
});

// ---------- staff: GET /order-requests and search
test('list: owner flag, staff names and open requests from one read', async () => {
  const { rpc, calls } = rpcStub({ data: [{ id: 1 }], error: null });
  const out = await go(rpc, 'GET', '/order-requests', null, true);
  assert.equal(out.status, 200);
  assert.deepEqual(out.body, { owner: true, staff: ['Fern', 'Rach'], requests: [{ id: 1 }] });
  assert.deepEqual(calls.map(c => c.fn), ['order_request_list_open']);
});

test('list error is a 500, never an empty success', async () => {
  const { rpc } = rpcStub({ data: null, error: { message: 'boom' } });
  assert.equal((await go(rpc, 'GET', '/order-requests')).status, 500);
});

test('search: under 2 characters answers [] without a call; otherwise an array', async () => {
  let { rpc, calls } = rpcStub({ data: [{ stock_item_id: 1 }], error: null });
  assert.deepEqual((await go(rpc, 'GET', '/order-items/search?q=a')).body, []);
  assert.equal(calls.length, 0);
  const ok = await go(rpc, 'GET', '/order-items/search?q=' + encodeURIComponent('  oat milk '));
  assert.equal(ok.status, 200);
  assert.deepEqual(calls[0], { fn: 'order_item_search', args: { p_q: 'oat milk' } });
  ({ rpc } = rpcStub({ data: null, error: { message: 'x' } }));
  assert.equal((await go(rpc, 'GET', '/order-items/search?q=oat')).status, 500);
  ({ rpc } = rpcStub({ data: null, error: null }));
  assert.deepEqual((await go(rpc, 'GET', '/order-items/search?q=oat')).body, []);
});

test('search query is capped at 60 characters', async () => {
  const { rpc, calls } = rpcStub({ data: [], error: null });
  await go(rpc, 'GET', '/order-items/search?q=' + 'a'.repeat(100));
  assert.equal(calls[0].args.p_q.length, 60);
});

test('wrong methods are 405', async () => {
  const { rpc } = rpcStub({ data: null, error: null });
  assert.equal((await go(rpc, 'POST', '/order-items/search', {})).status, 405);
  assert.equal((await go(rpc, 'DELETE', '/order-requests', {})).status, 405);
  assert.equal((await own(rpc, 'POST', '/owner/due-today', {})).status, 405);
  assert.equal((await own(rpc, 'GET', '/owner/order-requests/4/status')).status, 405);
  assert.equal((await own(rpc, 'DELETE', '/owner/supplier-schedules')).status, 405);
});

// ---------- owner-only
test('every owner route is refused without the owner key, before any database call', async () => {
  const { rpc, calls } = rpcStub({ data: [], error: null });
  for (const [m, p, b] of [['GET', '/owner/due-today'], ['GET', '/owner/due-today?date=2026-12-07'], ['GET', '/owner/supplier-schedules'],
                           ['POST', '/owner/supplier-schedules', { supplier: 'A', order_days: ['Mon'] }],
                           ['POST', '/owner/order-requests/4/status', { op_id: OP, status: 'on_order' }]]) {
    const out = await own(rpc, m, p, b, false);
    assert.equal(out.status, 403, p);
  }
  assert.equal(calls.length, 0);
});

// ---------- owner: due today
test('due today: today in Melbourne by default, plus requests for suppliers not due', async () => {
  const suppliers = [{ supplier: 'A', minutes_to_cutoff: 130, lines: [] }, { supplier: 'B', lines: [] }];
  const open = [{ id: 1, supplier: 'A' }, { id: 2, supplier: 'C' }, { id: 3, supplier: null }];
  const { rpc, calls } = rpcStub((fn) => ({ data: fn === 'order_due_today' ? suppliers : open, error: null }));
  // 6 Dec 14:00 UTC is Monday 7 Dec 01:00 in Melbourne (AEDT)
  const out = await own(rpc, 'GET', '/owner/due-today', null, true, () => new Date('2026-12-06T14:00:00Z'));
  assert.equal(out.status, 200);
  assert.equal(out.body.date, '2026-12-07');
  assert.deepEqual(calls.find(c => c.fn === 'order_due_today').args, { p_date: '2026-12-07' });
  assert.deepEqual(out.body.suppliers, suppliers);
  assert.deepEqual(out.body.unscheduled.map(r => r.id), [2, 3]);
});

test('due today: ?date= (the Tomorrow toggle) is validated as a real date', async () => {
  const { rpc, calls } = rpcStub({ data: [], error: null });
  assert.equal((await own(rpc, 'GET', '/owner/due-today?date=2026-12-08')).status, 200);
  assert.deepEqual(calls[0].args, { p_date: '2026-12-08' });
  for (const bad of ['2026-02-30', '07/12/2026', 'tomorrow', '', '2026-12-8']) {
    const before = calls.length;
    assert.equal((await own(rpc, 'GET', '/owner/due-today?date=' + encodeURIComponent(bad))).status, 400, bad);
    assert.equal(calls.length, before);
  }
});

test('due today: either read failing is a 500, never an empty board', async () => {
  for (const failing of ['order_due_today', 'order_request_list_open']) {
    const { rpc } = rpcStub((fn) => fn === failing ? { data: null, error: { message: 'x' } } : { data: [], error: null });
    assert.equal((await own(rpc, 'GET', '/owner/due-today')).status, 500, failing);
  }
});

test('melbourneDate and validDate', () => {
  assert.equal(melbourneDate(new Date('2026-06-30T14:30:00Z')), '2026-07-01');   // AEST +10
  assert.equal(melbourneDate(new Date('2026-06-30T13:30:00Z')), '2026-06-30');
  assert.equal(validDate('2028-02-29'), true);
  assert.equal(validDate('2026-02-29'), false);
});

// ---------- owner: request status
test('status: needs op_id and a known status before the database; Josh is the actor', async () => {
  const { rpc, calls } = rpcStub({ data: { http: 200, body: { ok: true, request: { id: 4, status: 'on_order' } } }, error: null });
  assert.equal((await own(rpc, 'POST', '/owner/order-requests/4/status', { status: 'on_order' })).body.error, 'Missing op_id.');
  assert.equal((await own(rpc, 'POST', '/owner/order-requests/4/status', { op_id: OP, status: 'lost' })).body.error, 'Unknown status.');
  assert.equal((await own(rpc, 'POST', '/owner/order-requests/4/status', 'x')).status, 400);
  assert.equal(calls.length, 0);
  const out = await own(rpc, 'POST', '/owner/order-requests/4/status', { op_id: OP, status: 'on_order', by: 'Someone else' });
  assert.equal(out.status, 200);
  assert.deepEqual(calls[0], { fn: 'order_request_set_status', args: { p_id: 4, p_status: 'on_order', p_op_id: OP, p_by: 'Josh' } });
});

test('status: 409 already_closed and 404 are passed through; a lost reply is uncertain and replays', async () => {
  let { rpc } = rpcStub({ data: { http: 409, body: { ok: false, code: 'already_closed', request: { id: 4, status: 'received' } } }, error: null });
  const c = await own(rpc, 'POST', '/owner/order-requests/4/status', { op_id: OP, status: 'cancelled' });
  assert.equal(c.status, 409); assert.equal(c.body.request.status, 'received');
  ({ rpc } = rpcStub({ data: { http: 404, body: { ok: false, code: 'not_found' } }, error: null }));
  assert.equal((await own(rpc, 'POST', '/owner/order-requests/4/status', { op_id: OP, status: 'cancelled' })).status, 404);
  let n = 0;
  const s = rpcStub(() => (++n === 1 ? { data: null, error: { message: 'reset' } } : { data: { http: 200, body: { ok: true, replayed: true } }, error: null }));
  assert.equal((await own(s.rpc, 'POST', '/owner/order-requests/4/status', { op_id: OP, status: 'cancelled' })).status, 503);
  const again = await own(s.rpc, 'POST', '/owner/order-requests/4/status', { op_id: OP, status: 'cancelled' });
  assert.equal(again.body.replayed, true);
  assert.deepEqual(s.calls[0].args, s.calls[1].args);
});

// ---------- owner: supplier calendar
test('schedules: list returns the array; an error is 500', async () => {
  let { rpc } = rpcStub({ data: [{ supplier: 'A', missing: ['cutoff_local'] }], error: null });
  const out = await own(rpc, 'GET', '/owner/supplier-schedules');
  assert.equal(out.status, 200); assert.equal(out.body[0].missing[0], 'cutoff_local');
  ({ rpc } = rpcStub({ data: null, error: { message: 'x' } }));
  assert.equal((await own(rpc, 'GET', '/owner/supplier-schedules')).status, 500);
});

test('schedules: save passes only calendar fields; unknown fields and empty saves are refused up front', async () => {
  const { rpc, calls } = rpcStub({ data: { http: 200, body: { ok: true, schedule: { supplier: 'A' } } }, error: null });
  assert.equal((await own(rpc, 'POST', '/owner/supplier-schedules', { order_days: ['Mon'] })).body.error, 'Pick the supplier.');
  assert.equal((await own(rpc, 'POST', '/owner/supplier-schedules', { supplier: 'A' })).body.error, 'Nothing to save.');
  assert.equal((await own(rpc, 'POST', '/owner/supplier-schedules', { supplier: 'A', min_order_value: 50 })).body.error, 'Unknown field min_order_value.');
  assert.equal((await own(rpc, 'POST', '/owner/supplier-schedules', { supplier: 'A', notes: 'x' })).status, 400);
  assert.equal(calls.length, 0);
  const body = { supplier: ' A ', order_days: ['Mon', 'Wed'], cutoff_local: '13:00', order_channel: 'ordermentum', standing_order: null };
  const out = await own(rpc, 'POST', '/owner/supplier-schedules', body);
  assert.equal(out.status, 200);
  assert.deepEqual(calls[0], { fn: 'order_schedule_upsert', args: { p_supplier: 'A', p_body: { order_days: ['Mon', 'Wed'], cutoff_local: '13:00', order_channel: 'ordermentum', standing_order: null } } });
});

test('schedules: database 400/404 kept; a lost reply is uncertain (a re-send sets the same values)', async () => {
  let { rpc } = rpcStub({ data: { http: 400, body: { ok: false, code: 'invalid', error: 'Cut-off must be a time like 13:00.' } }, error: null });
  const b = await own(rpc, 'POST', '/owner/supplier-schedules', { supplier: 'A', cutoff_local: '1pm' });
  assert.equal(b.status, 400); assert.match(b.body.error, /13:00/);
  ({ rpc } = rpcStub({ data: { http: 404, body: { ok: false, code: 'not_found' } }, error: null }));
  assert.equal((await own(rpc, 'POST', '/owner/supplier-schedules', { supplier: 'Ad hoc', order_days: ['Mon'] })).status, 404);
  ({ rpc } = rpcStub({ data: null, error: { message: 'x' } }));
  const u = await own(rpc, 'POST', '/owner/supplier-schedules', { supplier: 'A', order_days: ['Mon'] });
  assert.equal(u.status, 503); assert.equal(u.body.code, 'uncertain');
});

test('storeroom hint permits one product, GET only, and no raw supplier or error data',async()=>{
  const url='/order-items/storeroom?id=17';
  const {rpc,calls}=rpcStub({data:8,error:null});
  for(const query of ['','?id=-1','?id=0','?id=4.2','?id=5&id=6','?id=5000000000000']){
    assert.equal((await go(rpc,'GET','/order-items/storeroom'+query)).status,400);
  }
  assert.equal((await go(rpc,'POST',url,{})).status,405);
  assert.equal(calls.length,0);
  assert.deepEqual(await go(rpc,'GET',url),{status:200,body:{stock_item_id:17,units:8}});
  assert.deepEqual(calls,[{fn:'grocer_storeroom_hint',args:{p_stock_item_id:17}}]);
  for(const reply of [{data:0},{data:null},{data:2},{data:4.5},{data:99999},{data:'9'},{data:{units:5,cost:14}},{data:8,error:{message:'internal'}},()=>{throw Error('offline')}]){
    assert.deepEqual((await go(rpcStub(reply).rpc,'GET',url)).body,{stock_item_id:17,units:null});
  }
});
