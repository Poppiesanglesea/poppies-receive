// Owner attention summary (v51): the route module, and the real index.ts with Supabase stubbed. Synthetic data only.
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { attentionRoute, shapeSection } from '../supabase/functions/delivery-app/attention.ts';

const thenable = (out) => ({ then(res) { res(out); } });
const SAMPLE = { ok: true, as_of: '2026-12-17T08:40:00Z',
  claims: { state: 'attention', count: 1, items: [{ supplier: 'Test Co', what: 'Short 2', kind: 'short', age_days: 3, secret: 'x' }] },
  pricing: { state: 'ok', count: 0, items: [], engine_pending_over_3_days: 0 },
  overdue: { state: 'attention', count: 7, items: [{ supplier: 'Veg Co', what: 'Celery', kind: 'tag', age_days: 10, id: 5, source_id: 's1' }] },
  automations: { state: 'weird', count: 3 },
  unusual: { state: 'ok', count: 0, items: [], sales_checked: false },
  costs: { state: 'attention', count: 8, items: [{ supplier: 'Unique Products', what: 'Pasta 400g', detail: 'Pack cost $4.75 to $5.59 (+18%) from 11 Nov. Shelf price not changed since.', age_days: 41, stock_item_id: 9 }] },
  cafe: { state: 'ok', count: 0, items: [], next_review: '2027-01-01' } };

test('owner gets five sections; unknown states become unavailable, never ok', async () => {
  const seen = [];
  const r = await attentionRoute((fn, a) => { seen.push([fn, a]); return thenable({ data: SAMPLE, error: null }); }, 'GET', '/owner/attention', true);
  assert.equal(r.status, 200); assert.deepEqual(seen, [['owner_attention', {}]]);
  assert.deepEqual(Object.keys(r.body), ['ok', 'as_of', 'claims', 'pricing', 'overdue', 'automations', 'unusual', 'costs', 'cafe']);
  assert.equal(r.body.costs.count, 8); assert.equal(r.body.costs.items[0].stock_item_id, undefined);
  assert.match(r.body.costs.items[0].detail, /\+18%/);
  assert.deepEqual(r.body.cafe, { state: 'ok', count: 0, items: [], next_review: '2027-01-01' });
  assert.deepEqual(r.body.automations, { state: 'unavailable', count: null, items: [] });
  assert.equal(r.body.claims.items[0].secret, undefined);
  assert.equal(r.body.overdue.items[0].source_id, 's1'); assert.equal(r.body.overdue.count, 7);
  assert.equal(r.body.unusual.sales_checked, false);
});

test('v53: database without the 20270120 sections reads as unavailable, never clear', async () => {
  const old = { ...SAMPLE }; delete old.costs; delete old.cafe;
  const r = await attentionRoute(() => thenable({ data: old, error: null }), 'GET', '/owner/attention', true);
  assert.equal(r.body.costs.state, 'unavailable'); assert.equal(r.body.cafe.state, 'unavailable');
  assert.equal(shapeSection({ state: 'ok', count: 0, items: [], next_review: 'soon<script>' }).next_review, undefined);
});

test('missing section is unavailable', () => {
  assert.equal(shapeSection(undefined).state, 'unavailable');
  assert.equal(shapeSection({ state: 'ok' }).state, 'unavailable');   // ok without a count is not clear
});

test('staff, wrong method, other paths and failures', async () => {
  const no = () => { throw new Error('must not be called'); };
  assert.equal((await attentionRoute(no, 'GET', '/owner/attention', false)).status, 403);
  assert.equal((await attentionRoute(no, 'POST', '/owner/attention', true)).status, 405);
  assert.equal(await attentionRoute(no, 'GET', '/owner/attention/x', true), null);
  const nf = await attentionRoute(() => thenable({ data: null, error: { code: 'PGRST202' } }), 'GET', '/owner/attention', true);
  assert.equal(nf.status, 503); assert.match(nf.body.error, /set up yet/);
  assert.equal((await attentionRoute(() => Promise.reject(new Error('x')), 'GET', '/owner/attention', true)).status, 503);
});

// ---- through the real index.ts
const SRC = new URL('../supabase/functions/delivery-app/', import.meta.url);
const KEY = 'a'.repeat(48);
const rpcCalls = [];
async function load() {
  const dir = mkdtempSync(join(tmpdir(), 'attention-index-'));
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
    rpc: (fn, args) => ({ then(resolve) { rpcCalls.push([fn, args]); resolve(fn === 'owner_attention' ? { data: SAMPLE, error: null } : { data: null, error: { message: 'no such fn ' + fn } }); } }),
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

test('index: staff device refused before any database call; no key 401; owner 200', async () => {
  rpcCalls.length = 0;
  assert.equal((await handler(new Request(BASE + '/owner/attention', { headers: { 'x-device-key': KEY } }))).status, 403);
  assert.equal(rpcCalls.filter(([fn]) => fn === 'owner_attention').length, 0);
  assert.equal((await handler(new Request(BASE + '/owner/attention'))).status, 401);
  const r = await handler(new Request(BASE + '/owner/attention', { headers: { 'x-device-key': KEY, 'x-owner-key': KEY } }));
  assert.equal(r.status, 200); assert.equal((await r.json()).claims.count, 1);
});

test('malformed counts never read as clear', () => {
  for (const bad of [{ state: 'ok' }, { state: 'ok', count: null, items: [] }, { state: 'ok', count: '', items: [] }, { state: 'ok', count: 2, items: [] },
    { state: 'ok', count: 0 }, { state: 'ok', count: 0, items: [{}] }, { state: 'ok', count: true, items: [] }, null, 'ok',
    { state: 'ok', count: 0, items: [], engine_pending_over_3_days: null }])
    assert.equal(shapeSection(bad).state, 'unavailable', JSON.stringify(bad));
  assert.equal(shapeSection({ state: 'ok', count: 0, items: [] }).state, 'ok');
  assert.equal(shapeSection({ state: 'ok', count: 0, items: [], engine_pending_over_3_days: 4 }).state, 'attention');
  assert.equal(shapeSection({ state: 'attention', count: null, items: [{ what: 'x' }] }).count, null);
});
