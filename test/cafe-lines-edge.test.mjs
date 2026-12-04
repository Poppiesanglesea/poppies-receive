// Café waiting lines (owner only): Edge routing/validation (cafe.ts) with a stubbed rpc, plus the owner-only wiring in index.ts.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { cafeOwnerRoute } from '../supabase/functions/owner-cafe-lines/cafe.ts';

const OP = '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
function rpcStub(reply) {
  const calls = [];
  const rpc = async (fn, args) => { calls.push({ fn, args }); return typeof reply === 'function' ? reply(fn, args) : reply; };
  return { rpc, calls };
}
const go = (rpc, method, path, body) => cafeOwnerRoute(rpc, method, path.split('?')[0], new URL('https://x/delivery-app' + path), async () => body);

test('only café owner paths are handled', async () => {
  const { rpc } = rpcStub({ data: null, error: null });
  assert.equal(await go(rpc, 'GET', '/retail-lines'), null);
  assert.equal(await go(rpc, 'GET', '/cafe-lines'), null);          // staff-style path is not a route at all
  assert.equal(await go(rpc, 'GET', '/owner/cafe-lines/x/search'), null);
});

test('owner-cafe-lines refuses anything without the owner key before routing', () => {
  const src = readFileSync(new URL('../supabase/functions/owner-cafe-lines/index.ts', import.meta.url), 'utf8');
  const check = src.indexOf('if (!w.owner) return json(');
  const call = src.indexOf('cafeOwnerRoute((fn');
  assert.ok(check > 0 && call > check, 'owner check comes first');
  const auth = readFileSync(new URL('../supabase/functions/owner-cafe-lines/auth.ts', import.meta.url), 'utf8');
  const shared = readFileSync(new URL('../supabase/functions/delivery-app/auth.ts', import.meta.url), 'utf8');
  assert.equal(auth, shared, 'auth.ts is an exact copy of the staff app auth');
});

test('suggest takes up to 40 numeric ids and returns an object', async () => {
  const s = rpcStub({ data: { '5': [] }, error: null });
  const out = await go(s.rpc, 'GET', '/owner/cafe-lines/suggest?ids=5,x,-2,7');
  assert.deepEqual(out, { status: 200, body: { '5': [] } });
  assert.deepEqual(s.calls[0], { fn: 'delivery_cafe_suggest', args: { p_ids: [5, 7] } });
  const none = rpcStub({ data: null, error: null });
  assert.deepEqual(await go(none.rpc, 'GET', '/owner/cafe-lines/suggest?ids='), { status: 200, body: {} });
  assert.equal(none.calls.length, 0);
});

test('list', async () => {
  const { rpc, calls } = rpcStub({ data: { cards: [{ source_id: 's', lines: [] }] }, error: null });
  const out = await go(rpc, 'GET', '/owner/cafe-lines');
  assert.deepEqual(out, { status: 200, body: { cards: [{ source_id: 's', lines: [] }] } });
  assert.equal(calls[0].fn, 'delivery_cafe_lines_list');
  const e = await go(rpcStub({ data: null, error: { message: 'x' } }).rpc, 'GET', '/owner/cafe-lines');
  assert.equal(e.status, 500);
});

test('search passes the query and 404s a line that is no longer waiting', async () => {
  const s = rpcStub({ data: [{ stock_item_id: 1 }], error: null });
  const out = await go(s.rpc, 'GET', '/owner/cafe-lines/12/search?q=vanilla');
  assert.equal(out.status, 200);
  assert.deepEqual(s.calls[0], { fn: 'delivery_cafe_search', args: { p_unmatched_id: 12, p_q: 'vanilla' } });
  assert.equal((await go(rpcStub({ data: null, error: null }).rpc, 'GET', '/owner/cafe-lines/12/search?q=x')).status, 404);
});

test('preview validates the item and amount before calling the database', async () => {
  const s = rpcStub({ data: { ok: true }, error: null });
  assert.equal((await go(s.rpc, 'POST', '/owner/cafe-lines/5/preview', { stock_item_id: 0, count_per_invoice_unit: 1 })).status, 400);
  assert.equal((await go(s.rpc, 'POST', '/owner/cafe-lines/5/preview', { stock_item_id: 3, count_per_invoice_unit: 0 })).status, 400);
  assert.equal((await go(s.rpc, 'POST', '/owner/cafe-lines/5/preview', { stock_item_id: 3, count_per_invoice_unit: 'abc' })).status, 400);
  assert.equal(s.calls.length, 0);
  const ok = await go(s.rpc, 'POST', '/owner/cafe-lines/5/preview', { stock_item_id: 3, count_per_invoice_unit: '2.5', match_text: ' Syrup 1L ' });
  assert.equal(ok.status, 200);
  assert.deepEqual(s.calls[0].args, { p_unmatched_id: 5, p_body: { stock_item_id: 3, count_per_invoice_unit: 2.5, match_text: 'Syrup 1L' } });
});

test('map needs an op_id and reports a lost reply as uncertain', async () => {
  const s = rpcStub({ data: { ok: true }, error: null });
  assert.equal((await go(s.rpc, 'POST', '/owner/cafe-lines/5/map', { stock_item_id: 3, count_per_invoice_unit: 1 })).status, 400);
  const ok = await go(s.rpc, 'POST', '/owner/cafe-lines/5/map', { op_id: OP, stock_item_id: 3, count_per_invoice_unit: 1 });
  assert.equal(ok.status, 200);
  assert.deepEqual(s.calls[0], { fn: 'delivery_cafe_answer', args: { p_unmatched_id: 5, p_action: 'map', p_body: { stock_item_id: 3, count_per_invoice_unit: 1 }, p_op_id: OP, p_by: 'Josh' } });
  const lost = await go(rpcStub({ data: null, error: { message: 'timeout' } }).rpc, 'POST', '/owner/cafe-lines/5/map', { op_id: OP, stock_item_id: 3, count_per_invoice_unit: 1 });
  assert.equal(lost.status, 503);
  assert.equal(lost.body.code, 'uncertain');
});

test('not-stock needs a reason; ignore_future only when explicitly true', async () => {
  const s = rpcStub({ data: { ok: true }, error: null });
  assert.equal((await go(s.rpc, 'POST', '/owner/cafe-lines/5/not-stock', { op_id: OP, reason: '  ' })).status, 400);
  await go(s.rpc, 'POST', '/owner/cafe-lines/5/not-stock', { op_id: OP, reason: 'Freight', ignore_future: 'yes' });
  assert.deepEqual(s.calls[0].args.p_body, { reason: 'Freight', ignore_future: false });
});

test('database refusals map to 400/404, not 200', async () => {
  const s = rpcStub({ data: { ok: false, code: 'invalid', error: 'Pick the item.' }, error: null });
  assert.equal((await go(s.rpc, 'POST', '/owner/cafe-lines/5/map', { op_id: OP, stock_item_id: 3, count_per_invoice_unit: 1 })).status, 400);
  const n = rpcStub({ data: { ok: false, code: 'not_found' }, error: null });
  assert.equal((await go(n.rpc, 'POST', '/owner/cafe-lines/5/map', { op_id: OP, stock_item_id: 3, count_per_invoice_unit: 1 })).status, 404);
});
