// Staff app error log (delivery-app v53) through the real index.ts and errorlog.ts. Supabase, pdf-lib, fetch and
// EdgeRuntime are stubbed; database errors come back through the tracked fetch exactly as PostgREST would send them.
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const SRC = new URL('../supabase/functions/delivery-app/', import.meta.url);
const KEY = 'a'.repeat(48);
const BASE = 'https://x.supabase.co/functions/v1/delivery-app';
const logs = [];          // log_app_error calls
const warns = [];         // console.error fallbacks
let pending = [];         // EdgeRuntime.waitUntil promises
let failRpc = {};         // fn -> PostgREST error body
let logFails = false;     // the log write itself fails
let setupStatus = 200;    // new-stock-setup hand-off reply

async function load() {
  const dir = mkdtempSync(join(tmpdir(), 'errorlog-'));
  for (const f of readdirSync(SRC)) if (f.endsWith('.ts')) {
    let t = readFileSync(new URL(f, SRC), 'utf8');
    if (f === 'index.ts') t = t.replace('from "jsr:@supabase/supabase-js@2"', 'from "./sb-stub.ts"').replace('from "npm:pdf-lib@1.17.1"', 'from "./pdf-stub.ts"');
    writeFileSync(join(dir, f), t);
  }
  writeFileSync(join(dir, 'pdf-stub.ts'), 'export const PDFDocument = {};\n');
  writeFileSync(join(dir, 'sb-stub.ts'), 'export function createClient(_u: string, _k: string, opts?: any) { return globalThis.__mk(opts); }\n');
  const q = (data) => { const o = { select: () => o, eq: () => o, in: () => o, neq: () => o, order: () => o, limit: () => o, is: () => o,
    maybeSingle: async () => ({ data, error: null }), then: (r) => r({ data: [], error: null }) }; return o; };
  globalThis.__mk = (opts) => {
    const tracked = opts?.global?.fetch;
    if (!tracked) return {   // SB_LOG: the log writer
      rpc: async (fn, args) => {
        if (logFails) throw new Error('database is down');
        logs.push({ fn, ...args });
        return { data: 'logged', error: null };
      },
    };
    return {
      from: (t) => q(t === 'app_config' ? { value: KEY } : null),
      rpc: (fn) => ({ then(resolve, reject) {
        (async () => {
          if (failRpc[fn]) {
            const r = await tracked(`https://x.supabase.co/rest/v1/rpc/${fn}`, { method: 'POST' });
            const body = await r.json();
            return { data: null, error: body };
          }
          const data = { shift_notes_list: { today: '2026-12-18', open: [], done_today: [] }, delivery_tasks_list: [], delivery_open_job_ages: {},
            shift_handover: { labels_ready: [], counts_done: [] }, shift_label_board: { labels: [] }, delivery_recent_list: { recent: [] } }[fn];
          return { data: data ?? null, error: data === undefined ? { message: 'no such fn ' + fn } : null };
        })().then(resolve, reject);
      } }),
      storage: { from: () => ({ createSignedUrls: async () => ({ data: [], error: null }) }) },
    };
  };
  let handler;
  globalThis.Deno = { env: { get: (k) => (k === 'SUPABASE_URL' ? 'https://x.supabase.co' : 'stub') }, serve: (h) => { handler = h; } };
  globalThis.EdgeRuntime = { waitUntil(p) { pending.push(p); } };
  globalThis.fetch = async (url) => {
    const u = String(url);
    if (u.includes('/rest/v1/rpc/')) {
      const fn = u.split('/').pop();
      return new Response(JSON.stringify(failRpc[fn]), { status: 400, headers: { 'content-type': 'application/json' } });
    }
    if (u.includes('/functions/v1/new-stock-setup')) {
      if (setupStatus === 0) throw new TypeError('fetch failed');
      return new Response('{}', { status: setupStatus });
    }
    throw new Error('unexpected fetch ' + u);
  };
  console.error = (...a) => warns.push(a.join(' '));
  await import(join(dir, 'index.ts'));
  return handler;
}
const handler = await load();
const settle = async () => { for (let i = 0; i < 5; i++) { const p = pending; pending = []; await Promise.all(p); await new Promise((r) => setImmediate(r)); } };
const get = (path, headers = { 'x-device-key': KEY }) => handler(new Request(BASE + path, { headers }));
const reset = () => { logs.length = 0; warns.length = 0; failRpc = {}; logFails = false; setupStatus = 200; };

test('a 500 is logged once, with the real database error behind the staff wording', async () => {
  reset();
  failRpc.delivery_recent_list = { code: 'XX000', message: 'could not read block 7 in file "base/1/2"', details: 'Key (name)=(Fern Smith)', hint: null };
  const r = await get('/recent-deliveries');
  assert.equal(r.status, 500);
  assert.deepEqual(await r.json(), { error: "Couldn't load deliveries right now." }, 'staff wording unchanged');
  await settle();
  assert.equal(logs.length, 1);
  const l = logs[0];
  assert.equal(l.fn, 'log_app_error');
  assert.equal(l.p_source, 'server'); assert.equal(l.p_route, '/recent-deliveries'); assert.equal(l.p_status, 500);
  assert.match(l.p_message, /^XX000: could not read block 7 in file "…"$/);
  assert.ok(!JSON.stringify(l).includes('Fern'), 'details (row values) are never stored');
  assert.match(l.p_build, /^delivery-app v53/);
});

test('a reply that is already the database message is logged with it; ids in the route become :id', async () => {
  reset();
  failRpc.delivery_tasks_list = { code: '57014', message: 'canceling statement due to statement timeout' };
  const r = await get('/deliveries');
  assert.equal(r.status, 500);
  await settle();
  assert.equal(logs.length, 1);
  assert.equal(logs[0].p_message, '57014: canceling statement due to statement timeout');
});

test('a failing part inside /today is logged although /today answers 200', async () => {
  reset();
  failRpc.delivery_tasks_list = { code: '57014', message: 'canceling statement due to statement timeout' };
  const r = await get('/today?skip=/retail-lines');
  assert.equal(r.status, 200);
  const b = await r.json();
  assert.equal(b.parts['/deliveries'].status, 500);
  assert.equal(b.parts['/notes'].status, 200);
  await settle();
  assert.deepEqual(logs.map((l) => [l.p_route, l.p_status]), [['/deliveries', 500]], 'only the failing part, once');
});

test('4xx replies are never logged', async () => {
  reset();
  assert.equal((await get('/recent-deliveries?month=bad')).status, 400);
  assert.equal((await get('/nope')).status, 404);
  assert.equal((await get('/today', { 'x-device-key': 'b'.repeat(48) })).status, 401);
  await settle();
  assert.equal(logs.length, 0);
});

test('a failed log write leaves the staff reply unchanged and falls back to console.error', async () => {
  reset();
  logFails = true;
  failRpc.delivery_recent_list = { code: 'XX000', message: 'boom' };
  const r = await get('/recent-deliveries');
  assert.equal(r.status, 500);
  assert.deepEqual(await r.json(), { error: "Couldn't load deliveries right now." });
  await settle();
  assert.equal(logs.length, 0);
  assert.equal(warns.length, 1);
  assert.match(warns[0], /app_error_log write failed/);
  assert.ok(!warns[0].includes(KEY));
  reset();
  assert.equal((await get('/health')).status, 200, 'still answering');
});

test('a background hand-off to new-stock-setup that fails is logged as background', async () => {
  reset();
  setupStatus = 503;
  const r = await get('/recent');   // starts the 10-minute set-up sweep in the background
  assert.equal(r.status, 200);
  await settle();
  assert.deepEqual(logs.map((l) => [l.p_source, l.p_route, l.p_status, l.p_message]), [['background', '/new-stock-setup', 503, 'set-up hand-off (sweep) answered 503']]);
});

const post = (body, headers = { 'x-device-key': KEY }) => handler(new Request(BASE + '/client-errors', { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body }));

test('/client-errors needs a valid key and refuses more than 10 errors or 8 KB', async () => {
  reset();
  const one = JSON.stringify({ errors: [{ kind: 'page', message: 'x is undefined', route: 'today' }] });
  assert.equal((await post(one, {})).status, 401);
  assert.equal((await post(one, { 'x-device-key': 'b'.repeat(48) })).status, 401);
  const eleven = JSON.stringify({ errors: Array.from({ length: 11 }, () => ({ kind: 'page', message: 'x' })) });
  assert.equal((await post(eleven)).status, 413);
  const big = JSON.stringify({ errors: [{ kind: 'page', message: 'y'.repeat(9000) }] });
  assert.equal((await post(big)).status, 413);
  assert.equal((await post('not json')).status, 400);
  assert.equal((await handler(new Request(BASE + '/client-errors', { headers: { 'x-device-key': KEY } }))).status, 405);
  await settle();
  assert.equal(logs.length, 0, 'refusals are not logged');
});

test('/client-errors records page and network errors, cleaned, and is never logged itself', async () => {
  reset();
  const body = JSON.stringify({ errors: [
    { kind: 'page', message: "TypeError: can't read 'qty' of null at https://poppiesanglesea.github.io/x/#key=" + 'c'.repeat(48) + ' call 0412 345 678', route: 'Today', build: 'page 2026-12-18', count: 3 },
    { kind: 'page', message: 'TypeError: Load failed', route: '/receipts/9b2f4a3e-1111-4a2b-8c3d-1234567890ab/submit' },
  ] });
  const r = await post(body);
  assert.equal(r.status, 200);
  assert.deepEqual(await r.json(), { ok: true, received: 2 });
  await settle();
  assert.equal(logs.length, 2);
  assert.equal(logs[0].p_source, 'page'); assert.equal(logs[0].p_route, '/today'); assert.equal(logs[0].p_count, 3);
  assert.equal(logs[0].p_message, "TypeError: can't read 'qty' of null at <link> call <number>", 'code names and apostrophes kept');
  assert.equal(logs[1].p_source, 'network', 'dropped Wi-Fi is network');
  assert.equal(logs[1].p_route, '/receipts/:id/submit');
  for (const l of logs) assert.ok(!JSON.stringify(l).includes('c'.repeat(20)) && !JSON.stringify(l).includes('0412'));
});

test('cleanMessage and normaliseRoute', async () => {
  const { cleanMessage, normaliseRoute } = await import(new URL('errorlog.ts', SRC));
  assert.equal(cleanMessage('bad key ' + 'ab12'.repeat(12)), 'bad key <key>');
  assert.equal(cleanMessage('GET /notes?from=2026-12-18&to=2026-12-25 failed'), 'GET /notes failed');
  assert.equal(cleanMessage('ring +61 412 345 678 or fern@example.com'), 'ring <number> or <email>');
  assert.equal(cleanMessage('relation "shift_notes" violates "Fern Smith"'), 'relation "shift_notes" violates "…"');
  assert.equal(cleanMessage('token eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoiYW5vbiJ9.sig'), 'token <key>');
  assert.equal(cleanMessage('x'.repeat(500)).length, 300);
  assert.equal(cleanMessage("Invalid name 'Fern Smith' for note 'abc'"), "Invalid name '…' for note 'abc'");
  assert.equal(cleanMessage('delivery_price_cache_refresh failed'), 'delivery_price_cache_refresh failed', 'names without digits stay');
  assert.equal(normaliseRoute('/functions/v1/delivery-app/deliveries/AbC_123:x.y/boxes/42/report'), '/deliveries/:id/boxes/:id/report');
  assert.equal(normaliseRoute('/tasks/17/count?x=1'), '/tasks/:id/count');
});
