// Staff Help chat (v49 draft) through the real index.ts: the key gate, Help off without the Anthropic secret, look-ups
// running through the app's own staff routes, and the owner-only report. Supabase, pdf-lib and the model are stubbed.
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const SRC = new URL('../supabase/functions/delivery-app/', import.meta.url);
const KEY = 'a'.repeat(48);
const calls = [];
const helpCalls = [];
const modelReqs = [];
async function load() {
  const dir = mkdtempSync(join(tmpdir(), 'help-index-'));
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
    // Supabase returns a lazy thenable without Promise.catch.
    rpc: (fn, args) => ({then(resolve){
      if (fn === 'staff_shop_pass') return resolve({ data: false, error: null });   // v56: not a staff Home pass either
      calls.push(fn);
      const data = { help_access:{ok:args?.p_install===CHAT,until_ms:Date.now()+10000}, shift_notes_list: { today: '2026-12-06', open: [{ id: 1, kind: 'heads_up', body: 'Till 2 sticky' }], done_today: [] },
        delivery_tasks_list: [{ source_id: 's1', supplier: 'Veg Co', tasks: [] }],
        delivery_retail_lines_list: { new_stock_mode: 'live', cards: [{ source_id: 'r1', open: 2, lines: [] }] },
        shift_handover: { labels_ready: [], counts_done: [] },
        calendar_range: { notes: [], use_by: [], deliveries: [] },
        help_claim: { ok: true, used: 3, cap: 60 }, help_log: { ok: true }, help_escalated: { ok: true, marked: 1 },
        help_report: { questions: 2, chats: 1, cost_usd: 0.001, offered_josh: 1, escalated: 0, unresolved: 1, outcomes: [], topics: [], by_day: [] } }[fn];
      if (fn.startsWith('help_')) helpCalls.push([fn, args]);
      resolve({ data: data ?? null, error: data === undefined ? { message: 'no such fn ' + fn } : null });
    }}),
    storage: { from: () => ({ createSignedUrls: async () => ({ data: [], error: null }) }) },
  };
  globalThis.__CFG = KEY;
  let handler;
  globalThis.Deno = { env: { get: (k) => (k === 'SUPABASE_URL' ? 'https://x.supabase.co' : k === 'ANTHROPIC_API_KEY' ? globalThis.__AKEY : 'stub') }, serve: (h) => { handler = h; } };
  globalThis.EdgeRuntime = { waitUntil() {} };
  await import(join(dir, 'index.ts'));
  return handler;
}

globalThis.__AKEY = 'test-key';
const handler = await load();
const BASE = 'https://x.supabase.co/functions/v1/delivery-app';
const CHAT = '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
const post = (path, body, headers = { 'x-device-key': KEY }) => handler(new Request(BASE + path, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(body) }));
let script = [];
globalThis.fetch = async (url, init) => {
  assert.equal(url, 'https://api.anthropic.com/v1/messages');
  assert.equal(init.headers['x-api-key'], 'test-key');
  modelReqs.push(JSON.parse(init.body));
  return new Response(JSON.stringify(script.shift()), { status: 200 });
};

test('/help needs the device key: a wrong key is 401 and calls nothing', async () => {
  const r = await post('/help', { installation:CHAT, chat_id: CHAT, messages: [{ role: 'user', text: 'hi' }] }, { 'x-device-key': 'b'.repeat(48) });
  assert.equal(r.status, 401); assert.equal(helpCalls.length, 0); assert.equal(modelReqs.length, 0);
});

test('/help: the look-up runs through the staff /today route, answer comes back, usage logged', async () => {
  calls.length = 0;
  script = [
    { stop_reason: 'tool_use', content: [{ type: 'tool_use', id: 't1', name: 'today_overview', input: {} }], usage: { input_tokens: 10, output_tokens: 5 } },
    { stop_reason: 'end_turn', content: [{ type: 'text', text: 'Till 2 is sticky today.' }], usage: { input_tokens: 10, output_tokens: 5 } },
  ];
  const r = await post('/help', { installation:CHAT, chat_id: CHAT, messages: [{ role: 'user', text: 'any heads-ups?' }], screen: 'Today' }, { 'x-device-key': KEY, 'x-owner-key': KEY });
  assert.equal(r.status, 200);
  const b = await r.json();
  assert.equal(b.answer, 'Till 2 is sticky today.');
  assert.ok(calls.includes('shift_notes_list') && calls.includes('delivery_tasks_list'));
  const tr = modelReqs.at(-1).messages.at(-1).content[0];
  assert.match(tr.content, /Till 2 sticky/);
  assert.deepEqual(helpCalls.map(([fn]) => fn), ['help_access','help_claim', 'help_log']);
});

test('/help/escalated marks the chat; the owner report is refused to staff and served to the owner key', async () => {
  const e = await post('/help/escalated', { installation:CHAT, chat_id: CHAT });
  assert.equal(e.status, 200);
  const staff = await handler(new Request(BASE + '/owner/help-report', { headers: { 'x-device-key': KEY } }));
  assert.equal(staff.status, 403);
  const owner = await handler(new Request(BASE + '/owner/help-report?days=7', { headers: { 'x-device-key': KEY, 'x-owner-key': KEY } }));
  assert.equal(owner.status, 200);
  const b = await owner.json();
  assert.equal(b.days, 7); assert.equal(b.unresolved, 1);
});

test('pilot rejects missing and second installations before billing or reporting',async()=>{
  const before=modelReqs.length;
  helpCalls.length=0;
  for(const path of ['/help','/help/escalated']){
    for(const installation of [undefined,CHAT.replace('6f1','7f1')]){
      const r=await post(path,{installation,chat_id:CHAT,messages:[{role:'user',text:'test'}]});
      assert.equal(r.status,403);
    }
  }
  assert.equal(modelReqs.length,before);
  assert.ok(helpCalls.every(([fn,args])=>fn==='help_access'&&args.p_mode==='use'));
});
test('only staff iPad registration takes the tablet path and cannot request arbitrary modes',async()=>{
  const headers={'x-device-key':KEY,'user-agent':'Mozilla/5.0 (Macintosh; Intel Mac OS X) Safari'};
  const register=(mode,h)=>post('/help/access',{installation:CHAT,mode},h);
  assert.equal((await register('ipad',headers)).status,200);
  assert.equal((await register('ipad',{...headers,'x-owner-key':KEY})).status,403);
  assert.equal((await register('ipad',{...headers,'user-agent':'iPhone'})).status,403);
  assert.equal((await register('use',headers)).status,403);
});
