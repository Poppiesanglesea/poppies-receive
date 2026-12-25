// 22 Dec 2026 hardening, synthetic, no network:
//   delivery-app v55: a send that fails in the database is "try again" (500), never "already sent" (409).
//   new-stock-setup: a cut-off plan is an error the sweep retries, never saved as decisions.
import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { mkdtempSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const KEY = 'a'.repeat(48), ID = '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
let update = {}, background = 0;
const SRC = new URL('../supabase/functions/delivery-app/', import.meta.url);
const dir = mkdtempSync(join(tmpdir(), 'hardening-'));
for (const f of readdirSync(SRC)) if (f.endsWith('.ts')) writeFileSync(join(dir, f), readFileSync(new URL(f, SRC), 'utf8')
  .replace('from "jsr:@supabase/supabase-js@2"', 'from "./sb-stub.ts"').replace('from "npm:pdf-lib@1.17.1"', 'from "./pdf-stub.ts"'));
writeFileSync(join(dir, 'pdf-stub.ts'), 'export const PDFDocument = {};\n');
writeFileSync(join(dir, 'sb-stub.ts'), 'export function createClient() { return globalThis.__SBH; }\n');
globalThis.__SBH = {
  rpc: async () => ({ data: null, error: null }),
  from(table) {
    let op = 'select';
    const q = { then: (ok, no) => Promise.resolve(op === 'update' ? update : { data: table === 'app_config' ? { value: KEY }
      : table === 'delivery_receipts' ? { id: ID, status: 'ready', supplier: 'S', department: 'Grocer', source_id: 's', extraction: { lines: [] } } : null, error: null }).then(ok, no) };
    for (const m of ['select', 'eq', 'in', 'neq', 'order', 'limit', 'maybeSingle', 'lt']) q[m] = () => q;
    for (const m of ['insert', 'update', 'upsert']) q[m] = () => { op = m; return q; };
    return q;
  },
};
let handler;
globalThis.Deno = { env: { get: (k) => (k === 'SUPABASE_URL' ? 'https://x.supabase.co' : 'stub') }, serve: (h) => { handler = h; } };
globalThis.EdgeRuntime = { waitUntil() { background++; } };
globalThis.fetch = async () => new Response('{}');
await import(join(dir, 'index.ts'));
const send = async () => { background = 0; const r = await handler(new Request(`https://x.supabase.co/functions/v1/delivery-app/receipts/${ID}/submit`, { method: 'POST',
  headers: { 'content-type': 'application/json', 'x-device-key': KEY }, body: JSON.stringify({ lines: [{ description: 'Soap', qty: 1 }] }) })); return { status: r.status, body: await r.json() }; };

test('send: database failure is 500 "try again" and starts no set-up', async () => {
  update = { data: null, error: { message: 'secret detail' } };
  assert.deepEqual(await send(), { status: 500, body: { error: "Couldn't send. Try again." } });
  assert.equal(background, 0);
});
test('send: another device got there first is still "already sent"', async () => {
  update = { data: [], error: null };
  assert.equal((await send()).status, 409);
});
test('send: a good send is submitted and set-up starts', async () => {
  update = { data: [{ id: ID }], error: null };
  assert.deepEqual(await send(), { status: 200, body: { status: 'submitted' } }); assert.equal(background, 1);
});

function setup(stop_reason) {
  let h; const saved = [], rpcs = [];
  const SB = { rpc: async (n) => { rpcs.push(n); return { error: null, data: n === 'new_stock_premap' ? { ok: true } : n === 'canonical_supplier' ? 'S' : [] }; },
    storage: { from: () => ({ download: async () => ({ data: null }) }) },
    from(table) {
      let op = 'select';
      const q = { then: (ok, no) => Promise.resolve({ error: null, data: op !== 'select' ? null : table === 'delivery_receipts' ? { id: 'r', status: 'submitted', supplier: 'S', department: 'Grocer', submitted_lines: [{}] }
        : table === 'app_config' ? { value: 'live' } : table === 'new_stock_lines' ? [{ id: 1, line_no: 1, status: 'pending', input: {} }, { id: 2, line_no: 2, status: 'pending', input: {} }] : null }).then(ok, no) };
      for (const m of ['select', 'eq', 'in', 'order', 'limit', 'maybeSingle', 'lt']) q[m] = () => q;
      for (const m of ['insert', 'update']) q[m] = (b) => { op = m; if (b.decision) saved.push(b.decision); return q; };
      return q;
    } };
  const src = stripTypeScriptTypes(readFileSync(new URL('../supabase/functions/new-stock-setup/index.ts', import.meta.url), 'utf8').replace(/^import .*createClient.*;$/m, ''));
  vm.runInContext(src, vm.createContext({ createClient: () => SB, Deno: { env: { get: () => 'hook' }, serve: (f) => { h = f; } }, Request, Response, Headers, Date, Uint8Array, btoa,
    fetch: async () => new Response(JSON.stringify({ stop_reason, content: [{ type: 'tool_use', input: { lines: [{ line_no: 1, action: 'not_stock', confidence: 1 }] } }] })) }));
  return { saved, rpcs, go: () => h(new Request('https://x.invalid', { method: 'POST', headers: { 'x-poppies-key': 'hook' }, body: '{"receipt_id":"r"}' })) };
}
test('set-up: a cut-off plan saves nothing and applies nothing', async () => {
  const s = setup('max_tokens');
  assert.equal((await s.go()).status, 500); assert.deepEqual(s.saved, []); assert.ok(!s.rpcs.includes('new_stock_apply'));
});
test('set-up: a whole plan is saved as before', async () => {
  const s = setup('tool_use');
  assert.equal((await s.go()).status, 200); assert.equal(s.saved.length, 2);
});
