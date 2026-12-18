// Josh's reply box on waiting set-ups (17 Dec 2026): page, owner function and new-stock-setup v9. No network, no live data.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import vm from 'node:vm';
const read = p => readFileSync(new URL('../' + p, import.meta.url), 'utf8');
const script = read('index.html').match(/<script>([\s\S]*?)<\/script>/)[1];
const settle = async (n = 12) => { for (let i = 0; i < n; i++) await new Promise(r => setImmediate(r)); };
const line = (decision, extra = {}) => ({ id: 7, status: 'needs_josh', note: 'n', input: { description: 'CE BIO RED SAUERKRAUT 330g' }, decision, delivery_receipts: {}, ...extra });
const VAR = { action: 'new_variation', item_name: 'Ceres Organics - Sauerkraut', variation_name: 'Red 330g', blank_sibling_name: '680g', confidence: 0.7 };

function page(reply = { ok: true, status: 200, body: { ok: true } }) {
  const els = new Map(), reqs = [];
  const el = id => { if (!els.has(id)) els.set(id, { value: '', innerHTML: '', disabled: false }); return els.get(id); };
  const ctx = vm.createContext({ location: { hash: '' }, localStorage: { getItem: () => 'a'.repeat(48), removeItem() {} }, window: { scrollTo() {} },
    document: { getElementById: el, addEventListener() {}, querySelector: () => null },
    fetch: async (url, o) => { reqs.push({ url, body: o?.body }); const r = /owner-setup-reply/.test(url) ? reply : { ok: true, status: 200, body: [] }; return { ok: r.ok, status: r.status, json: async () => r.body }; },
    setTimeout: () => 0, clearTimeout() {}, history: { replaceState() {} }, encodeURIComponent, Date });
  vm.runInContext(script, ctx);
  return { ctx, el, reqs, sent: () => reqs.filter(r => /owner-setup-reply/.test(r.url)) };
}
test('a waiting line shows the plan, a suggested price and the reply box', () => {
  const h = page().ctx.setupPlan(line(VAR, { price: { price: 5.5, explain: 'Same markup' }, input: { josh_note: '<b>put on tile</b>' } }));
  assert.match(h, /Add <b>Red 330g<\/b> to the existing tile <b>Ceres Organics - Sauerkraut<\/b>, and name the original option <b>680g<\/b>/);
  assert.match(h, /value="5\.50"/); assert.match(h, /Update the plan/); assert.match(h, /Setting a price approves this plan/);
  assert.match(h, /&lt;b&gt;put on tile/); assert.doesNotMatch(h, /<b>put on tile/);
});
test('unsure has no create button; already-in-Square and not-stock confirm without a price', () => {
  const { ctx } = page();
  const u = ctx.setupPlan(line({ action: 'unsure' })); assert.doesNotMatch(u, /setPrice|setupConfirm/); assert.match(u, /setupReply\(7\)/);
  assert.match(ctx.setupPlan(line({ action: 'known', existing_stock_item_id: 3 })), /Yes, match it/);
  assert.doesNotMatch(ctx.setupPlan(line({ action: 'known', existing_stock_item_id: null })), /setPrice|setupConfirm/);
  assert.match(ctx.setupPlan(line({ action: 'not_stock' })), /Yes, leave it out/);
});
test('a reply posts once, only to the owner function; an empty box sends nothing', async () => {
  const a = page(); a.el('n7').value = '  '; a.ctx.setupReply(7); await settle(); assert.equal(a.sent().length, 0);
  a.el('n7').value = 'Put it on the Sauerkraut tile'; a.ctx.setupReply(7); a.ctx.setupReply(7); await settle();
  assert.equal(a.sent().length, 1); assert.match(a.sent()[0].url, /\/owner-setup-reply\/lines\/7\/reply$/);
  assert.deepEqual(JSON.parse(a.sent()[0].body), { note: 'Put it on the Sauerkraut tile' });
});
test('the old plan cannot be created while a reply is being worked out, and a failure unlocks it with the words kept', async () => {
  const a = page({ ok: false, status: 502, body: { error: 'No plan' } }); a.el('n7').value = 'change it'; a.el('p7').value = '5';
  a.ctx.setupReply(7); assert.equal(a.el('sp7').disabled, true); a.ctx.setPrice(7); await settle();
  assert.equal(a.reqs.filter(r => /owner\/price/.test(r.url)).length, 0);
  assert.equal(a.el('sp7').disabled, false); assert.equal(a.el('n7').value, 'change it'); assert.match(a.el('nm7').innerHTML, /No plan/);
});

// ---- owner function
const OWNER = 'a'.repeat(48), DEVICE = 'b'.repeat(48);
function ownerFn(setup = { status: 200, body: { ok: true } }) {
  let handler; const out = [];
  const src = stripTypeScriptTypes((read('supabase/functions/owner-setup-reply/auth.ts') + '\n' + read('supabase/functions/owner-setup-reply/index.ts')).replace(/^import .*;$/mg, '').replace(/^export /mg, ''));
  const SB = { from: () => { let k; const q = { select: () => q, eq: (_, v) => { k = v; return q; }, maybeSingle: async () => ({ data: { value: k === 'delivery_owner_key' ? OWNER : DEVICE }, error: null }) }; return q; } };
  vm.runInNewContext(src, { createClient: () => SB, Deno: { env: { get: k => k === 'SUPABASE_URL' ? 'https://synthetic' : 'hook' }, serve: f => { handler = f; } }, Response, Request, URL, Headers, Map, JSON, Date, Promise,
    fetch: async (url, o) => { out.push({ url, headers: o.headers, body: JSON.parse(o.body) }); return new Response(JSON.stringify(setup.body), { status: setup.status }); } });
  return { out, req: (path, headers, body = {}) => handler(new Request('https://x/functions/v1/owner-setup-reply' + path, { method: 'POST', headers, body: JSON.stringify(body) })) };
}
test('the shop iPad and a wrong key are refused before set-up is called', async () => {
  for (const h of [{ 'x-device-key': DEVICE }, { 'x-owner-key': DEVICE }, {}]) { const a = ownerFn(); const r = await a.req('/lines/7/reply', h, { note: 'abc' }); assert.equal(r.status, 403); assert.equal(a.out.length, 0); }
});
test('owner reply and confirm send only their own fields', async () => {
  const a = ownerFn(), h = { 'x-owner-key': OWNER };
  await a.req('/lines/7/reply', h, { note: ' fix it ', josh_price: 1 }); await a.req('/lines/7/confirm', h, { josh_price: 1 });
  assert.deepEqual(a.out.map(o => o.body), [{ line_id: 7, josh_note: 'fix it' }, { line_id: 7, josh_ok: true }]);
  assert.equal((await a.req('/lines/7/reply', h, { note: 'x'.repeat(601) })).status, 400); assert.equal((await a.req('/lines/7/price', h)).status, 404);
});
test('internal set-up errors are not shown', async () => {
  const r = await ownerFn({ status: 500, body: { error: 'anthropic 500 secret' } }).req('/lines/7/reply', { 'x-owner-key': OWNER }, { note: 'abc' });
  assert.doesNotMatch(JSON.stringify(await r.json()), /anthropic/);
});

// ---- new-stock-setup v9
function setup({ status = 'needs_josh', plan = VAR, lost = false, decision = VAR, receipt = null } = {}) {
  let handler; const writes = [], rpcs = [], ai = [];
  const src = stripTypeScriptTypes(read('supabase/functions/new-stock-setup/index.ts').replace(/^import .*createClient.*;$/m, ''));
  const SB = {
    rpc: async (name, args) => { rpcs.push({ name, args }); return { error: null, data: name === 'canonical_supplier' ? 'Ceres Organics' : name === 'new_stock_candidates' ? [{ square_item_id: 'IT', category: 'Grocer > Pantry' }]
      : name === 'suggest_new_item_price' ? { price: 5.5 } : name === 'new_stock_apply' ? { status: 'known' } : [] }; },
    storage: { from: () => ({ download: async () => ({ data: null }) }) },
    from(table) { let op = 'select', body, sel; const q = { select: s => { sel = s; return q; }, eq: () => q, in: () => q, order: () => q, lt: () => q, limit: () => q, maybeSingle: () => q,
      insert: b => { op = 'insert'; body = b; return q; }, update: b => { op = 'update'; body = b; return q; },
      then(res, rej) { let data = null;
        if (op !== 'select') { writes.push({ table, op, body }); data = table === 'new_stock_lines' && sel === 'id' ? (lost ? [] : [{ id: 7 }]) : null; }
        else if (table === 'new_stock_lines') data = /^status$/.test(sel || '') ? [{ status: 'known' }] : { id: 7, line_no: 2, receipt_id: 'r', status, input: { description: 'D', invoice_unit_cost_ex: 17.04, staff_units_per_invoice_unit: 6 }, decision };
        else if (table === 'delivery_receipts') data = receipt ?? { supplier: 'Ceres', department: 'Grocer', photo_paths: [] };
        else if (table === 'app_config') data = { value: 'live' }; else if (table === 'delivery_tasks') data = [];
        return Promise.resolve({ data, error: null }).then(res, rej); } }; return q; } };
  vm.runInNewContext(src, { createClient: () => SB, Deno: { env: { get: () => 'synthetic-hook' }, serve: f => { handler = f; } }, Response, Request, JSON, Date, Number, String, Object, Promise, Math, btoa, Uint8Array,
    fetch: async (u, o) => { ai.push(JSON.parse(o.body)); return new Response(JSON.stringify({ content: [{ type: 'tool_use', input: { lines: plan ? [{ line_no: 2, square_item_id: 'IT', sibling_stock_item_id: 3088, taxable: false, reason: 'ok', ...plan }] : [] } }] })); } });
  return { writes, rpcs, ai, req: b => handler(new Request('https://x', { method: 'POST', headers: { 'x-poppies-key': 'synthetic-hook' }, body: JSON.stringify(b) })), lineWrites: () => writes.filter(w => w.table === 'new_stock_lines') };
}
test('a reply re-plans one line with the note and a rule price, and creates nothing', async () => {
  const a = setup(), r = await a.req({ line_id: 7, josh_note: 'Put it on Sauerkraut as Red 330g' }); assert.equal(r.status, 200);
  assert.match(a.ai[0].system, /josh_note is an instruction from the owner/);
  const sent = JSON.parse(a.ai[0].messages[0].content.at(-1).text).lines; assert.equal(sent.length, 1); assert.equal(sent[0].josh_note, 'Put it on Sauerkraut as Red 330g'); assert.ok(sent[0].previous_plan);
  const w = a.lineWrites(); assert.equal(w.length, 1); assert.equal(w[0].body.status, undefined); assert.equal(w[0].body.josh_price, null); assert.equal(w[0].body.price.price, 5.5);
  const p = a.rpcs.find(x => x.name === 'suggest_new_item_price').args; assert.equal(p.p_unit_cost_ex, 2.84); assert.equal(p.p_category, 'Pantry');
  assert.ok(!a.rpcs.some(x => /apply|wire/.test(x.name)));
});
test('no plan back, a line already handled, or one changed meanwhile is refused', async () => {
  const none = setup({ plan: null }); assert.equal((await none.req({ line_id: 7, josh_note: 'abc' })).status, 502); assert.equal(none.lineWrites().length, 0);
  const done = setup({ status: 'created' }); assert.equal((await done.req({ line_id: 7, josh_note: 'abc' })).status, 409); assert.equal(done.ai.length, 0);
  assert.equal((await setup({ lost: true }).req({ line_id: 7, josh_note: 'abc' })).status, 409);
});
test('confirm works only for a linked match or not stock, never for a new product', async () => {
  for (const decision of [VAR, { action: 'unsure' }, { action: 'known' }]) { const a = setup({ decision }); assert.equal((await a.req({ line_id: 7, josh_ok: true })).status, 409); assert.equal(a.writes.length, 0); }
  const a = setup({ decision: { action: 'known', existing_stock_item_id: 5 } }); assert.equal((await a.req({ line_id: 7, josh_ok: true })).status, 200);
  assert.equal(a.lineWrites()[0].body.input.josh_match, true); assert.ok(a.rpcs.some(x => x.name === 'new_stock_apply'));
});
test('staff lines cannot carry josh_ fields, and the staff prompt is unchanged by the owner rules', () => {
  const s = read('supabase/functions/new-stock-setup/index.ts');
  assert.match(s, /input: noJosh\(l\)/); assert.match(s, /withNote \? SYSTEM \+ JOSH_RULES : SYSTEM/);
});

test('a staff submission carrying josh_ fields is saved without them', async () => {
  const a = setup({ receipt: { id: 'r', status: 'submitted', supplier: 'Ceres', department: 'Grocer', photo_paths: [],
    submitted_lines: [{ description: 'D', josh_match: true, josh_note: 'make it', josh_ok: true, staff_units_per_invoice_unit: 6 }] } });
  await a.req({ receipt_id: 'r' });
  const ins = a.writes.find(w => w.table === 'new_stock_lines' && w.op === 'insert'); assert.ok(ins);
  assert.deepEqual(JSON.parse(JSON.stringify(ins.body)), [{ receipt_id: 'r', line_no: 1, input: { description: 'D', staff_units_per_invoice_unit: 6 } }]);
});
test('a second price or confirm tap on a line already taken is refused and runs nothing', async () => {
  for (const b of [{ line_id: 7, josh_price: 5.5 }, { line_id: 7, josh_ok: true }]) {
    const a = setup({ lost: true, decision: { action: 'known', existing_stock_item_id: 5 } }); const r = await a.req(b);
    assert.equal(r.status, 409); assert.ok(!a.rpcs.some(x => x.name === 'new_stock_apply'));
  }
  const a = setup({ decision: { action: 'known', existing_stock_item_id: 5 } }); assert.equal((await a.req({ line_id: 7, josh_price: 5.5 })).status, 200);
  assert.ok(a.rpcs.some(x => x.name === 'new_stock_apply'));
});
