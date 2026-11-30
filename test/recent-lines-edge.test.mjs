// One invoice's lines (recent.ts): routing, id validation, errors and the allowlisted, cost-redacted reply. Synthetic data.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { recentLinesRoute, shapeInvoice } from '../supabase/functions/delivery-app/recent.ts';

const LINE = { line_no: 1, description: 'Honey 500g', qty: 6, unit: 'each', department: 'Grocer', sku: 'H1', status: 'booked',
  stock_item_id: 17, stock_name: 'Honey', unit_price_ex_gst: 5, line_total_ex_gst: 30, raw: { secret: 'x' }, extra: 'y' };
const INV = { source_id: 'inv:1', supplier: 'Supplier A', invoice_number: '100', invoice_date: '2026-11-30', open_jobs: 1,
  total_ex: 30, raw: { pdf: 'x' }, debug: 'z', lines: [LINE,
    { line_no: 2, description: 'Oats', qty: '2.5', unit: 'kg', status: 'waiting', stock_item_id: 9, stock_name: 'Leak', unit_price_ex_gst: 4 },
    { line_no: 3, description: 'Odd', qty: null, status: 'weird' }] };
function rpcStub(reply) {
  const calls = [];
  const rpc = async (fn, args) => { calls.push({ fn, args }); return typeof reply === 'function' ? reply(fn, args) : reply; };
  return { rpc, calls };
}
const COST = /unit_price|line_total|total_ex|price|cost/i;
const keysDeep = (o) => typeof o !== 'object' || o === null ? [] : Object.entries(o).flatMap(([k, v]) => [k, ...keysDeep(v)]);

test('other paths are not handled; the plain list route is left alone', async () => {
  const { rpc, calls } = rpcStub({ data: INV, error: null });
  assert.equal(await recentLinesRoute(rpc, 'GET', '/recent-deliveries', false), null);
  assert.equal(await recentLinesRoute(rpc, 'GET', '/recent-deliveries/a/b', false), null);
  assert.equal(await recentLinesRoute(rpc, 'GET', '/deliveries/inv:1', false), null);
  assert.equal(calls.length, 0);
});

test('staff reply: lines with qty, unit and status, and no cost or raw field anywhere, even if the database sent them', async () => {
  const { rpc, calls } = rpcStub({ data: INV, error: null });
  const out = await recentLinesRoute(rpc, 'GET', '/recent-deliveries/inv%3A1', false);
  assert.equal(out.status, 200);
  assert.deepEqual(calls[0], { fn: 'delivery_invoice_lines', args: { p_source_id: 'inv:1', p_owner: false } });
  assert.equal(out.body.owner, false);
  assert.deepEqual(keysDeep(out.body).filter(k => COST.test(k) || ['raw', 'extra', 'debug', 'secret', 'pdf'].includes(k)), []);
  assert.equal(JSON.stringify(out.body).includes('"x"'), false);
  assert.deepEqual(out.body.lines.map(l => [l.description, l.qty, l.unit, l.status]),
    [['Honey 500g', 6, 'each', 'booked'], ['Oats', 2.5, 'kg', 'waiting'], ['Odd', null, null, 'not_booked']]);
  assert.equal(out.body.lines[0].stock_name, 'Honey');
  assert.equal(out.body.lines[1].stock_name, null, 'a product name is only shown for a booked line');
  assert.equal(out.body.open_jobs, 1);
});

test('owner reply: line costs and total, still no raw or unlisted fields', async () => {
  const { rpc, calls } = rpcStub({ data: INV, error: null });
  const out = await recentLinesRoute(rpc, 'GET', '/recent-deliveries/inv:1', true);
  assert.deepEqual(calls[0].args, { p_source_id: 'inv:1', p_owner: true });
  assert.equal(out.body.total_ex, 30);
  assert.equal(out.body.lines[0].unit_price_ex_gst, 5);
  assert.equal(out.body.lines[0].line_total_ex_gst, 30);
  assert.deepEqual(keysDeep(out.body).filter(k => ['raw', 'extra', 'debug', 'secret', 'pdf'].includes(k)), []);
});

test('a truthy non-boolean owner flag is not treated as owner', async () => {
  const { rpc, calls } = rpcStub({ data: INV, error: null });
  const out = await recentLinesRoute(rpc, 'GET', '/recent-deliveries/inv:1', 'yes');
  assert.equal(calls[0].args.p_owner, false);
  assert.equal(out.body.total_ex, undefined);
});

test('missing, invalid or malformed ids are 400 before any database call; unknown is 404', async () => {
  const { rpc, calls } = rpcStub({ data: null, error: null });
  for (const bad of ['%E0%A4%A', 'inv%201', 'inv%2F1', 'a'.repeat(121), '%00']) {
    const out = await recentLinesRoute(rpc, 'GET', '/recent-deliveries/' + bad, false);
    assert.equal(out?.status, 400, bad);
  }
  assert.equal(calls.length, 0);
  const nf = await recentLinesRoute(rpc, 'GET', '/recent-deliveries/nope', false);
  assert.equal(nf.status, 404);
  for (const data of [[], 'x', 5]) {
    const r = rpcStub({ data, error: null });
    assert.equal((await recentLinesRoute(r.rpc, 'GET', '/recent-deliveries/x', false)).status, 404);
  }
});

test('database errors and thrown calls are 500 with no database message', async () => {
  let { rpc } = rpcStub({ data: null, error: { message: 'relation invoice_lines secret detail' } });
  let out = await recentLinesRoute(rpc, 'GET', '/recent-deliveries/x', true);
  assert.equal(out.status, 500);
  assert.doesNotMatch(JSON.stringify(out.body), /relation|secret/);
  out = await recentLinesRoute(async () => { throw new Error('socket secret'); }, 'GET', '/recent-deliveries/x', true);
  assert.equal(out.status, 500);
  assert.doesNotMatch(JSON.stringify(out.body), /socket|secret/);
});

test('only GET', async () => {
  const { rpc } = rpcStub({ data: INV, error: null });
  assert.equal((await recentLinesRoute(rpc, 'POST', '/recent-deliveries/x', true)).status, 405);
});

test('shapeInvoice tolerates a missing lines array and bad dates', () => {
  const s = shapeInvoice({ supplier: 'A', invoice_date: '30/11/2026' }, false);
  assert.deepEqual(s.lines, []);
  assert.equal(s.invoice_date, null);
  assert.equal(s.open_jobs, 0);
});
