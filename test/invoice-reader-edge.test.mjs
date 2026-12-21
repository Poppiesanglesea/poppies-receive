// invoice-reader v11 (22 Dec 2026): a database hiccup or a cut-off read must never look like success. Synthetic, no network.
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import vm from 'node:vm';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import * as derive from '../supabase/functions/invoice-reader/derive.ts';

const source = stripTypeScriptTypes(readFileSync(new URL('../supabase/functions/invoice-reader/index.ts', import.meta.url), 'utf8')
  .replace(/^import .*$/gm, ''));
const INV = { kind: 'invoice', invoice_number: '77', invoice_date: '2026-12-22', customer_label: null, totals: { subtotal: 20, gst: 2, total: 22 },
  lines: [{ description: 'Soap', qty: 2, unit_price: 10, line_total: 20 }] };
// fail: "table:op" or an rpc name -> how many times it fails (Infinity = always); skip: how many calls work first
function app({ fail = {}, skip = {}, reply = { stop_reason: 'tool_use', content: [{ type: 'tool_use', input: INV }] }, mode = 'live' } = {}) {
  let handler; const work = [], writes = [], rpcs = [], asked = [];
  const left = { ...fail }, pass = { ...skip };
  const bad = (k) => (pass[k] > 0 ? (pass[k]--, null) : left[k] > 0 ? (left[k]--, { data: null, error: { message: 'synthetic outage' } }) : null);
  const SB = {
    rpc: async (name, args) => {
      rpcs.push({ name, args });
      return bad(name) ?? { error: null, data: name === 'canonical_supplier' ? args.p : name === 'invoice_fn_book' ? { status: 'booked' } : name === 'match_product_map' ? [] : true };
    },
    from(table) {
      let op = 'select', body, key;
      const q = { then(ok, no) {
        const err = bad(`${table}:${op}`) ?? (key && bad(`${table}:${key}`));
        if (!err && op !== 'select') writes.push({ table, op, body });
        const data = op === 'select' && table === 'app_config' ? { value: key === 'invoice_fn_mode' ? mode : '' }
          : table === 'processed_invoices' && q.many ? [] : null;
        return Promise.resolve(err ?? { data, error: null }).then(ok, no);
      } };
      for (const m of ['select', 'ilike', 'neq', 'not', 'order', 'maybeSingle']) q[m] = () => q;
      q.limit = () => { q.many = true; return q; };
      q.eq = (k, v) => { if (k === 'key') key = v; return q; };
      for (const m of ['insert', 'update', 'upsert']) q[m] = (b) => { op = m; body = b; return q; };
      return q;
    },
  };
  const ctx = vm.createContext({ ...derive, createClient: () => SB, console: { error() {} }, setTimeout: (f) => f(), Response, Request, Headers, Date,
    EdgeRuntime: { waitUntil: (p) => work.push(p) },
    Deno: { env: { get: (k) => (k === 'POPPIES_INVOICE_HOOK_KEY' ? 'hook' : 'x') }, serve: (h) => { handler = h; } },
    fetch: async (url, o) => { asked.push(JSON.parse(o.body)); return { ok: true, status: 200, json: async () => structuredClone(reply) }; } });
  vm.runInContext(source, ctx);
  return { writes, rpcs, asked, async send(headers = { 'x-poppies-key': 'hook' }, body = { drive_file_id: 'd1', supplier_folder: 'Soap Co', business_unit_folder: 'Gift Store', pdf_base64: 'AA' }) {
    const r = await handler(new Request('https://example.invalid/', { method: 'POST', headers, body: JSON.stringify(body) }));
    await Promise.all(work);
    return { status: r.status, body: await r.json() };
  } };
}
const booked = (a) => a.rpcs.some((x) => x.name === 'invoice_fn_book');
const last = (a) => a.writes.filter((w) => w.table === 'invoice_ingest_queue').at(-1)?.body;

test('a normal invoice is accepted and booked once', async () => {
  const a = app(), r = await a.send();
  assert.deepEqual([r.status, r.body.status, booked(a), last(a).status], [202, 'accepted', true, 'booked']);
});
test('switched off still answers off', async () => {
  const r = await app({ mode: 'off' }).send();
  assert.deepEqual([r.status, r.body.status], [200, 'off']);
});
for (const [name, fail] of [
  ['the on/off setting', { 'app_config:invoice_fn_mode': Infinity }], ['the live-supplier list', { 'app_config:invoice_fn_live_suppliers': Infinity }],
  ['the queue', { 'invoice_ingest_queue:select': Infinity }], ['earlier bookings', { 'processed_invoices:select': Infinity }],
  ['the supplier name', { canonical_supplier: Infinity }], ['saving the queue row', { 'invoice_ingest_queue:upsert': Infinity }],
]) test(`database failure on ${name}: 503, nothing read or booked`, async () => {
  const a = app({ fail }), r = await a.send();
  assert.equal(r.status, 503); assert.equal(a.asked.length, 0); assert.equal(booked(a), false);
  assert.ok(!['off', 'accepted'].includes(r.body.status));
});
test('a key check the database could not answer is 503, a wrong key is still 401', async () => {
  const b = { action: 'xero_attachment', bill_id: 'b' };
  assert.equal((await app({ fail: { xero_proxy_key_ok: Infinity } }).send({ 'x-proxy-key': 'k' }, b)).status, 503);
  assert.equal((await app().send({ 'x-poppies-key': 'nope' })).status, 401);
});
test('a cut-off read is an error and never booked', async () => {
  const a = app({ reply: { stop_reason: 'max_tokens', content: [{ type: 'tool_use', input: { ...INV, totals: {} } }] } });
  await a.send();
  assert.equal(booked(a), false); assert.equal(last(a).status, 'error'); assert.match(last(a).hold_reason, /cut off/);
});
test('no subtotal: missing lines are caught against the printed total, matching ones book', async () => {
  const reply = (totals) => ({ stop_reason: 'tool_use', content: [{ type: 'tool_use', input: { ...INV, totals } }] });
  const short = app({ reply: reply({ subtotal: null, gst: null, total: 90 }) }); await short.send();
  assert.equal(booked(short), false); assert.equal(last(short).status, 'held'); assert.match(last(short).hold_reason, /printed total 90/);
  assert.equal(short.asked.length, 2, 're-read once with the stronger model');
  const inc = app({ reply: reply({ subtotal: null, gst: 1.82, total: 20 }) }); await inc.send(); assert.equal(booked(inc), true);
  const ex = app({ reply: reply({ subtotal: null, gst: 2, total: 22 }) }); await ex.send(); assert.equal(booked(ex), true);
});
test('a booked invoice keeps its status when the first save fails', async () => {
  const a = app({ fail: { 'invoice_ingest_queue:update': 2 } }); await a.send();
  assert.equal(last(a).status, 'booked');
});
test('a duplicate check that fails during reading stops the booking', async () => {
  const a = app({ skip: { 'processed_invoices:select': 1 }, fail: { 'processed_invoices:select': 1 } });   // first look-up works, second fails
  const r = await a.send();
  assert.equal(r.status, 202); assert.equal(booked(a), false); assert.equal(last(a).status, 'error');
});
