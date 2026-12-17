// Owner item sales (v50): the route module, and the real index.ts with Supabase stubbed as a thenable without .catch().
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { itemSalesRoute, shapeItemSales, ITEM_SALES_ROUTE } from '../supabase/functions/delivery-app/item-sales.ts';

const FIG = (u, g = 0) => ({ from: '2026-12-11', to: '2026-12-17', units: u, orders: 2, gross_cents: g, discount_cents: 100, net_cents: g - 100, gst_cents: 91 });
const SAMPLE = { ok: true, stock_item_id: 5, name: 'Test oats', linked: true, money: true, today: '2026-12-17', data_to: '2026-12-17T06:30:00+00:00',
  variations: 2, refunds_included: false, last_7: FIG(3, 2500), last_28: FIG(7, 4500),
  weeks: Array.from({ length: 8 }, (_, i) => FIG(i, i * 100)), by_size: [{ size: '500g', ...FIG(6, 3000) }, { size: '1kg', ...FIG(1, 1500) }], extra: 'dropped' };
const thenable = (out) => ({ then(res) { res(out); } });   // the real query builder: then() only

test('route pattern accepts only a numeric product id', () => {
  assert.ok(ITEM_SALES_ROUTE.test('/owner/item-sales/123'));
  for (const p of ['/owner/item-sales/', '/owner/item-sales/abc', '/owner/item-sales/1/2', '/item-sales/1', '/owner/item-sales/1234567890123']) assert.ok(!ITEM_SALES_ROUTE.test(p), p);
});

test('owner gets units and money; other paths are not handled', async () => {
  const seen = [];
  const rpc = (fn, args) => { seen.push([fn, args]); return thenable({ data: SAMPLE, error: null }); };
  assert.equal(await itemSalesRoute(rpc, 'GET', '/owner/aged-jobs', true), null);
  const r = await itemSalesRoute(rpc, 'GET', '/owner/item-sales/5', true);
  assert.equal(r.status, 200);
  assert.deepEqual(seen, [['item_sales', { p_stock_item_id: 5, p_money: true }]]);
  assert.equal(r.body.last_7.units, 3); assert.equal(r.body.last_7.net_cents, 2400); assert.equal(r.body.last_28.gross_cents, 4500);
  assert.equal(r.body.weeks.length, 8); assert.equal(r.body.by_size[0].size, '500g');
  assert.equal(r.body.refunds_included, false); assert.equal(r.body.extra, undefined);
});

test('staff key, wrong method and bad results are refused', async () => {
  const rpc = () => { throw new Error('must not be called'); };
  assert.equal((await itemSalesRoute(rpc, 'GET', '/owner/item-sales/5', false)).status, 403);
  assert.equal((await itemSalesRoute(rpc, 'POST', '/owner/item-sales/5', true)).status, 405);
  const nf = await itemSalesRoute(() => thenable({ data: { ok: false, reason: 'not_found' }, error: null }), 'GET', '/owner/item-sales/9', true);
  assert.equal(nf.status, 404);
  const missing = await itemSalesRoute(() => thenable({ data: null, error: { code: 'PGRST202', message: 'Could not find the function public.item_sales' } }), 'GET', '/owner/item-sales/9', true);
  assert.equal(missing.status, 503); assert.match(missing.body.error, /set up yet/);
  const down = await itemSalesRoute(() => Promise.reject(new Error('down')), 'GET', '/owner/item-sales/9', true);
  assert.equal(down.status, 503);
});

test('unlinked product says so instead of showing zero sales', () => {
  const r = shapeItemSales({ ok: true, stock_item_id: 3, name: 'Unlinked', linked: false }, true);
  assert.deepEqual(r, { ok: true, stock_item_id: 3, name: 'Unlinked', linked: false, money: true });
});

test('units-only shape (for the later staff look-up) carries no money key anywhere', () => {
  const r = shapeItemSales(SAMPLE, false);
  assert.doesNotMatch(JSON.stringify(r), /cents|orders/);
  assert.equal(r.last_28.units, 7); assert.equal(r.by_size[1].units, 1);
});

// ---- through the real index.ts
const SRC = new URL('../supabase/functions/delivery-app/', import.meta.url);
const KEY = 'a'.repeat(48);
const rpcCalls = [];
async function load() {
  const dir = mkdtempSync(join(tmpdir(), 'item-sales-index-'));
  for (const f of readdirSync(SRC)) if (f.endsWith('.ts')) {
    let t = readFileSync(new URL(f, SRC), 'utf8');
    if (f === 'index.ts') t = t.replace('from "jsr:@supabase/supabase-js@2"', 'from "./sb-stub.ts"').replace('from "npm:pdf-lib@1.17.1"', 'from "./pdf-stub.ts"');
    writeFileSync(join(dir, f), t);
  }
  writeFileSync(join(dir, 'pdf-stub.ts'), 'export const PDFDocument = {};\n');
  writeFileSync(join(dir, 'sb-stub.ts'), 'export function createClient() { return globalThis.__SB; }\n');
  const q = (data) => { const o = { select: () => o, eq: () => o, in: () => o, neq: () => o, order: () => o, limit: () => o, maybeSingle: async () => ({ data, error: null }), then: (r) => r({ data: [], error: null }) }; return o; };
  globalThis.__SB = {
    from: (t) => q(t === 'app_config' ? { value: KEY } : null),
    rpc: (fn, args) => ({ then(resolve) { rpcCalls.push([fn, args]); resolve(fn === 'item_sales' ? { data: SAMPLE, error: null } : { data: null, error: { message: 'no such fn ' + fn } }); } }),
    storage: { from: () => ({ createSignedUrls: async () => ({ data: [], error: null }) }) },
  };
  let handler;
  globalThis.Deno = { env: { get: (k) => (k === 'SUPABASE_URL' ? 'https://x.supabase.co' : 'stub') }, serve: (h) => { handler = h; } };
  globalThis.EdgeRuntime = { waitUntil() {} };
  await import(join(dir, 'index.ts'));
  return handler;
}
const handler = await load();
const BASE = 'https://x.supabase.co/functions/v1/delivery-app';

test('index: staff device is refused before any database call; owner gets figures', async () => {
  rpcCalls.length = 0;
  const staff = await handler(new Request(BASE + '/owner/item-sales/5', { headers: { 'x-device-key': KEY } }));
  assert.equal(staff.status, 403);
  assert.equal(rpcCalls.filter(([fn]) => fn === 'item_sales').length, 0);
  const none = await handler(new Request(BASE + '/owner/item-sales/5'));
  assert.equal(none.status, 401);
  const owner = await handler(new Request(BASE + '/owner/item-sales/5', { headers: { 'x-device-key': KEY, 'x-owner-key': KEY } }));
  assert.equal(owner.status, 200);
  const b = await owner.json();
  assert.equal(b.name, 'Test oats'); assert.equal(b.last_7.net_cents, 2400);
  assert.deepEqual(rpcCalls.filter(([fn]) => fn === 'item_sales'), [['item_sales', { p_stock_item_id: 5, p_money: true }]]);
});
