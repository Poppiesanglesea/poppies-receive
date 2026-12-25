// 6 Dec 2026: GET /today (Edge v36) returns Today's five reads in one reply, through the same handler as the separate
// routes. Loads the real index.ts with the Supabase client and pdf-lib replaced by local stubs (no network).
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const SRC = new URL('../supabase/functions/delivery-app/', import.meta.url);
const KEY = 'a'.repeat(48);
const calls = [];
async function load() {
  const dir = mkdtempSync(join(tmpdir(), 'today-edge-'));
  for (const f of readdirSync(SRC)) if (f.endsWith('.ts')) {
    let t = readFileSync(new URL(f, SRC), 'utf8');
    if (f === 'index.ts') t = t.replace('from "jsr:@supabase/supabase-js@2"', 'from "./sb-stub.ts"').replace('from "npm:pdf-lib@1.17.1"', 'from "./pdf-stub.ts"');
    writeFileSync(join(dir, f), t);
  }
  writeFileSync(join(dir, 'pdf-stub.ts'), 'export const PDFDocument = {};\n');
  writeFileSync(join(dir, 'sb-stub.ts'), `
export function createClient() { return globalThis.__SB; }
`);
  const q = (data) => { const o = { select: () => o, eq: () => o, in: () => o, neq: () => o, order: () => o, limit: () => o, maybeSingle: async () => ({ data, error: null }), then: (r) => r({ data: [], error: null }) }; return o; };
  globalThis.__SB = {
    from: (t) => q(t === 'app_config' ? { value: globalThis.__CFG } : null),
    rpc: async (fn, args) => {
      if (fn === 'staff_shop_pass') return { data: false, error: null };   // v56: not a staff Home pass either
      calls.push(fn);
      // 17 Dec (Codex): stub the RPCs the routes really call, so every normal part is a genuine 200: /shift reads
      // shift_label_board (not shift_handover), calendar_range answers {http, body}, /deliveries also reads job ages.
      const data = { shift_notes_list: { today: '2026-12-06', open: [{ id: 1, kind: 'heads_up', body: 'Till 2 sticky' }], done_today: [] },
        delivery_tasks_list: [{ source_id: 's1', supplier: 'Veg Co', tasks: [{ id: 7, kind: 'tag', status: 'open', info: {} }] }],
        delivery_open_job_ages: { 7: 3 },
        delivery_retail_lines_list: { new_stock_mode: 'live', cards: [{ source_id: 'r1', open: 2, lines: [] }] },
        shift_label_board: { today: '2026-12-06', labels_ready: [], counts_done: [] },
        calendar_range: { http: 200, body: { ok: true, today: '2026-12-06', from: '2026-11-22', to: '2027-01-02', notes: [], use_by: [], deliveries: {}, suppliers: [] } } }[fn];
      const ms = globalThis.__DELAY?.[fn] ?? 0;
      if (ms) await new Promise((r) => setTimeout(r, ms));
      return { data: data ?? null, error: data === undefined ? { message: 'no such fn ' + fn } : null };
    },
    storage: { from: () => ({ createSignedUrls: async () => ({ data: [], error: null }) }) },
  };
  globalThis.__CFG = KEY;
  let handler;
  globalThis.Deno = { env: { get: (k) => (k === 'SUPABASE_URL' ? 'https://x.supabase.co' : 'stub') }, serve: (h) => { handler = h; } };
  globalThis.EdgeRuntime = { waitUntil() {} };
  await import(join(dir, 'index.ts'));
  return handler;
}
const handler = await load();
const get = (path, key = KEY) => handler(new Request('https://x.supabase.co/functions/v1/delivery-app' + path, { headers: { 'x-device-key': key } }));

test('/today: one reply holds the same answers as the five separate routes', async () => {
  const r = await get('/today?from=2026-11-22&to=2027-01-02');
  assert.equal(r.status, 200);
  const b = await r.json();
  assert.deepEqual(Object.keys(b.parts).sort(), ['/calendar?from=2026-11-22&to=2027-01-02', '/deliveries', '/notes', '/retail-lines', '/shift'].sort());
  for (const p of Object.keys(b.parts)) {
    const one = await get(p);
    assert.equal(b.parts[p].status, one.status, p);
    assert.deepEqual(b.parts[p].body, await one.json(), p);
  }
  for (const p of Object.keys(b.parts)) assert.equal(b.parts[p].status, 200, p + ' must be a real 200');
  assert.equal(b.parts['/deliveries'].body.cards[0].supplier, 'Veg Co');
  assert.equal(b.parts['/deliveries'].body.cards[0].tasks[0].age_days, 3, 'job ages are read');
  assert.equal(b.parts['/retail-lines'].body.cards[0].open, 2);
});

test('/today: without from/to it leaves the calendar out; a wrong key is a 401 with no reads', async () => {
  const b = await (await get('/today')).json();
  assert.ok(!Object.keys(b.parts).some(p => p.startsWith('/calendar')));
  calls.length = 0;
  const r = await get('/today', 'b'.repeat(48));
  assert.equal(r.status, 401);
  assert.equal(calls.length, 0);
});

test('/today: one failing part does not sink the others', async () => {
  const rpc = globalThis.__SB.rpc;
  globalThis.__SB.rpc = async (fn, args) => fn === 'shift_label_board' ? { data: null, error: { message: 'boom' } } : rpc(fn, args);
  const b = await (await get('/today')).json();
  globalThis.__SB.rpc = rpc;
  assert.ok(b.parts['/shift'].status >= 500);
  assert.equal(b.parts['/notes'].status, 200);
  assert.equal(b.parts['/deliveries'].status, 200);
});

test('/today: a slow retail read holds the whole bundle; ?skip=/retail-lines answers without waiting for it', async () => {
  globalThis.__DELAY = { delivery_retail_lines_list: 400 };
  try {
    let t = Date.now(); const full = await (await get('/today?from=2026-11-22&to=2027-01-02')).json();
    const slow = Date.now() - t;
    t = Date.now(); const fast = await (await get('/today?from=2026-11-22&to=2027-01-02&skip=/retail-lines')).json();
    const quick = Date.now() - t;
    assert.ok(slow >= 380, 'bundle waited for retail: ' + slow);
    assert.ok(quick < 200, 'skip answered without retail: ' + quick);
    assert.ok(full.parts['/retail-lines']); assert.equal(fast.parts['/retail-lines'], undefined);
    assert.deepEqual(fast.skipped, ['/retail-lines']);
    for (const p of Object.keys(fast.parts)) assert.equal(fast.parts[p].status, 200, p);
    t = Date.now(); const alone = await get('/notes'); assert.equal(alone.status, 200); assert.ok(Date.now() - t < 200, '/notes alone is fast');
  } finally { globalThis.__DELAY = null; }
});

test('/today: only known parts can be skipped', async () => {
  const b = await (await get('/today?skip=/notes,/shift,/x')).json();
  assert.ok(b.parts['/notes'] && b.parts['/shift']); assert.deepEqual(b.skipped, []);
});
