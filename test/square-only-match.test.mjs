// v23 (29 Nov 2026): "Match existing product" can pick a live Square product that has no Supabase link yet
// (e.g. Alter Eco - Blackout / Total). Search asks for them with ?square=1; saving links the product first
// (delivery_square_adopt, idempotent) and then runs the normal match on the new stock item.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';
import { retailRoute } from '../supabase/functions/delivery-app/retail.ts';

const OP = '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
const VAR = 'FXYNFS574YXF3GNLGAJXJUJN';
const staff = async () => ['Fern', 'Rach'];
function rpcStub(reply) {
  const calls = [];
  const rpc = async (fn, args) => { calls.push({ fn, args }); return reply(fn, args, calls.length); };
  return { rpc, calls };
}
const go = (rpc, method, path, body) =>
  retailRoute(rpc, method, path.split('?')[0], new URL('https://x/delivery-app' + path), async () => body, staff, false);
const answered = { data: { http: 200, body: { ok: true, line: { unmatched_id: 12, status: 'done' } } }, error: null };

// ---------- Edge (retail.ts)
test('search without square=1 uses the linked-only search (old pages unchanged)', async () => {
  const { rpc, calls } = rpcStub(() => ({ data: [], error: null }));
  await go(rpc, 'GET', '/retail-lines/12/search?q=total');
  assert.equal(calls[0].fn, 'delivery_retail_search');
});

test('search with square=1 also asks for unlinked Square products', async () => {
  const { rpc, calls } = rpcStub(() => ({ data: [{ square_only: true, square_variation_id: VAR, stock_item_id: null, name: 'X' }], error: null }));
  const out = await go(rpc, 'GET', '/retail-lines/12/search?q=total%20blackout&square=1');
  assert.equal(calls[0].fn, 'delivery_retail_search_all');
  assert.deepEqual(calls[0].args, { p_unmatched_id: 12, p_q: 'total blackout' });
  assert.equal(out.status, 200);
});

test('existing with a Square product: links it, then matches the new stock item (variation id not passed on)', async () => {
  const { rpc, calls } = rpcStub(fn => fn === 'delivery_square_adopt' ? { data: { ok: true, stock_item_id: 2500, adopted: true }, error: null } : answered);
  const out = await go(rpc, 'POST', '/retail-lines/12/existing', { op_id: OP, by: 'Fern', units: 12, square_variation_id: VAR, confirm: [] });
  assert.equal(out.status, 200);
  assert.deepEqual(calls.map(c => c.fn), ['delivery_square_adopt', 'delivery_retail_answer']);
  assert.deepEqual(calls[0].args, { p_unmatched_id: 12, p_variation_id: VAR, p_by: 'Fern' });
  assert.equal(calls[1].args.p_body.stock_item_id, 2500);
  assert.equal('square_variation_id' in calls[1].args.p_body, false);
  assert.equal(calls[1].args.p_op_id, OP);
});

test('existing with a Square product: link refused -> 400 with the reason, no match attempted', async () => {
  const { rpc, calls } = rpcStub(() => ({ data: { ok: false, code: 'not_eligible', error: 'That product is in a different department.' }, error: null }));
  const out = await go(rpc, 'POST', '/retail-lines/12/existing', { op_id: OP, by: 'Fern', units: 1, square_variation_id: VAR });
  assert.equal(out.status, 400);
  assert.equal(out.body.code, 'not_eligible');
  assert.equal(calls.length, 1);
});

test('existing with a Square product: lost reply while linking is "uncertain" (safe to retry, link is idempotent)', async () => {
  const { rpc } = rpcStub(() => ({ data: null, error: { message: 'timeout' } }));
  const out = await go(rpc, 'POST', '/retail-lines/12/existing', { op_id: OP, by: 'Fern', units: 1, square_variation_id: VAR });
  assert.equal(out.status, 503);
  assert.equal(out.body.code, 'uncertain');
});

test('existing with a malformed Square id is refused before any database call', async () => {
  for (const bad of ['', 'short', 'fxynfs574yxf3gnlgajxjujn', 'FXYNFS574YXF3GNLGAJXJUJN; x', 'A'.repeat(40)]) {
    const { rpc, calls } = rpcStub(() => answered);
    const out = await go(rpc, 'POST', '/retail-lines/12/existing', { op_id: OP, by: 'Fern', units: 1, square_variation_id: bad });
    assert.equal(out.status, 400, bad);
    assert.equal(calls.length, 0, bad);
  }
});

test('existing with a linked stock item is unchanged (no link call)', async () => {
  const { rpc, calls } = rpcStub(() => answered);
  await go(rpc, 'POST', '/retail-lines/12/existing', { op_id: OP, by: 'Fern', units: 6, stock_item_id: 17 });
  assert.deepEqual(calls.map(c => c.fn), ['delivery_retail_answer']);
});

test('a stock_item_id wins over a square_variation_id sent alongside it', async () => {
  const { rpc, calls } = rpcStub(() => answered);
  await go(rpc, 'POST', '/retail-lines/12/existing', { op_id: OP, by: 'Fern', units: 6, stock_item_id: 17, square_variation_id: VAR });
  assert.deepEqual(calls.map(c => c.fn), ['delivery_retail_answer']);
});

// ---------- Page (index.html)
const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const line = { unmatched_id: 12, status: 'open', description: 'Alter Eco Total Blackout 100% 75g', printed_pack: null, qty: 12, candidates: [] };
const card = { source_id: 'inv', supplier: 'Forage Company', department: 'Grocer', invoice_number: '87271', invoice_date: '2026-11-25', open: 1, lines: [line] };
function page(searchRows, picked) {
  const els = new Map(), reqs = [];
  const el = id => { if (!els.has(id)) els.set(id, { value: '', innerHTML: '', textContent: '' }); return els.get(id); };
  const ctx = vm.createContext({
    location: { hash: '' }, localStorage: { getItem: () => null }, window: { scrollTo() {} },
    document: { getElementById: el, querySelector: () => ({ value: picked }), addEventListener() {} },
    fetch: async (url, o) => {
      reqs.push({ url, body: o?.body ? JSON.parse(o.body) : null });
      if (/\/search\?/.test(url)) return { ok: true, status: 200, json: async () => searchRows };
      if (o?.body) return { ok: true, status: 200, json: async () => ({ ok: true, line: { ...line, status: 'done' } }) };
      return { ok: true, status: 200, json: async () => ({ cards: [card], staff: ['Fern'], new_stock_mode: 'live' }) };
    },
    card: structuredClone(card),
  });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  run('RETAIL={cards:[card],staff:["Fern"],new_stock_mode:"live"};retailScreen("inv")');
  run('openRetail(12,"existing")');
  el('retail-by').value = 'Fern'; el('retail-units').value = '1';
  return { run, el, reqs };
}
const sqRow = { stock_item_id: null, square_only: true, square_variation_id: VAR, name: 'Alter Eco - Blackout – Total', shelf_price: 9.9, barcode_match: true };
const linkedRow = { stock_item_id: 815, name: 'Alter Eco - Blackout – Sea Salt', shelf_price: 9.9, last_count: 12 };

test('page: search asks for Square products and lists them after linked ones, marked as first delivery', async () => {
  const a = page([linkedRow, sqRow], '815');
  a.el('retail-query').value = 'blackout';
  await a.run('retailSearch()');
  assert.match(a.reqs.find(r => /search/.test(r.url)).url, /[?&]square=1(&|$)/);
  const h = a.el('retail-results').innerHTML;
  assert.match(h, /value="815"/);
  assert.match(h, new RegExp(`value="sq:${VAR}"`));
  assert.match(h, /Total[\s\S]*in Square, first delivery · barcode matches/);
  assert.ok(h.indexOf('value="815"') < h.indexOf('value="sq:'));
});

test('page: saving a Square product sends square_variation_id and no stock_item_id', async () => {
  const a = page([sqRow], 'sq:' + VAR);
  await a.run('saveRetail()');
  const post = a.reqs.find(r => r.body && /existing$/.test(r.url));
  assert.ok(post, 'existing POST sent');
  assert.equal(post.body.square_variation_id, VAR);
  assert.equal('stock_item_id' in post.body, false);
});

test('page: saving a linked product still sends stock_item_id', async () => {
  const a = page([linkedRow], '815');
  await a.run('saveRetail()');
  const post = a.reqs.find(r => r.body && /existing$/.test(r.url));
  assert.equal(post.body.stock_item_id, 815);
  assert.equal('square_variation_id' in post.body, false);
});

test('page: nothing picked (or a tampered value) is refused locally', async () => {
  for (const v of ['', 'sq:bad', 'sq:', 'abc', '0', '-3']) {
    const a = page([], v);
    await a.run('saveRetail()');
    assert.equal(a.reqs.filter(r => r.body).length, 0, v);
    assert.match(a.el('retail-msg').textContent, /Choose the product/, v);
  }
});

test('page: a variation id is escaped into the radio value (no HTML injection from search results)', async () => {
  const a = page([{ ...sqRow, square_variation_id: '"><img src=x onerror=alert(1)>' }], '');
  a.el('retail-query').value = 'xx';
  await a.run('retailSearch()');
  assert.doesNotMatch(a.el('retail-results').innerHTML, /<img/);
});
