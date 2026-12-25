// Poppie's Owner, server side (supabase/functions/owner-home). No network and no database: made-up answers only.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { handle, PANELS, ACTIONS } from '../supabase/functions/owner-home/core.ts';
import { ownerFixtures } from '../scripts/owner-fixtures.mjs';

const OWN = 'e'.repeat(48), DEV = 'd'.repeat(48), PASS = 'a'.repeat(48), NOW = new Date('2026-12-25T07:00:00Z');
const cfg = async (k) => ({ delivery_owner_key: OWN, delivery_device_key: DEV })[k];
function setup(over = {}, conf = cfg) {
  const calls = [], real = ownerFixtures(() => NOW);
  const rpc = async (fn, args) => { calls.push(fn); const o = over[fn.replace('owner_home_', '')]; return o ? o(args, real) : real(fn, args); };
  return { calls, go: (path, headers = { 'x-owner-key': OWN }, body) => handle(rpc, conf, body === undefined ? 'GET' : 'POST', path, new Headers(headers), async () => body, () => NOW) };
}
const file = (p) => readFileSync(new URL('../' + p, import.meta.url), 'utf8');

test('nothing but the owner key gets in, and nothing is read or changed first', async () => {
  const s = setup();
  for (const h of [{}, { 'x-owner-key': DEV }, { 'x-owner-key': PASS }, { 'x-owner-key': OWN.slice(1) }, { 'x-device-key': OWN }, { 'x-device-key': DEV }, { 'x-staff-pass': OWN }, { authorization: 'Bearer ' + OWN }, { cookie: 'pd_owner=' + OWN }, { 'x-buyer-code': OWN }])
    for (const p of ['/who', '/act', '/nothing', ...PANELS.map((x) => '/' + x)]) for (const b of [undefined, { op_id: crypto.randomUUID(), action: 'staff', body: {} }]) assert.equal((await s.go(p, h, b)).status, 403);
  assert.deepEqual(s.calls, []);
  assert.equal((await s.go('/who')).status, 200);
});
test('if the stored key can’t be read, nobody gets in', async () => {
  const { ConfigUnavailable } = await import('../supabase/functions/owner-home/auth.ts');
  const s = setup({}, async () => { throw new ConfigUnavailable('delivery_owner_key'); });
  assert.equal((await s.go('/settings')).status, 503); assert.deepEqual(s.calls, []);
});
test('each panel fails alone, and never says why', async () => {
  const s = setup({ team: async () => ({ data: null, error: { message: 'secret row detail' } }), today: async () => { throw new Error('secret'); }, performance: async () => ({ data: 'nonsense', error: null }) });
  for (const p of PANELS) { const r = await s.go('/' + p); assert.equal(r.status, ['team', 'today', 'performance'].includes(p) ? 503 : 200, p); assert.ok(!JSON.stringify(r.body).includes('secret')); }
});
test('decisions still load when deliveries can’t be read: unknown, not zero', async () => {
  const c = (await setup({ deliveries: async () => ({ data: null, error: {} }) }).go('/decisions')).body.counts;
  assert.equal(c.days, null); assert.equal(c.unread, null); assert.equal(c.questions.count, 2);
});
test('deliveries: cancelled, conflicting and past-invoice days, by the kitchen’s rules', async () => {
  const { days, shop } = (await setup().go('/deliveries')).body, on = (i, who) => days[i].deliveries.find((d) => d.supplier === who);
  assert.equal(days.length, 14); assert.equal(on(3, 'Gumtree Dairy').status, 'not_coming');
  assert.match(on(1, 'Blue Gate Pastry').why, /2 orders for this day/); assert.equal(on(1, 'Blue Gate Pastry').status, 'check'); assert.equal(on(1, 'Blue Gate Pastry').lines[0].qty, 16);   // newest, not added up
  assert.equal(on(2, 'Harbour Bread').status, 'confirmed'); assert.equal(on(2, 'Blue Gate Pastry').status, 'check');
  assert.ok(days[2].kitchen.due >= 1 && days[2].cafe.due >= 1);   // an unsorted line counts for both
  assert.deepEqual(shop.map((x) => [x.supplier, x.like]), [['Baker South', ['Baker']], ['Synthetic Dry Goods', []]]);   // Gumtree Dairy is the same name, so it's hidden. Baker South isn't Baker
});
test('emails: what changed since the one before', async () => {
  const o = (await setup().go('/email')).body.orders.find((x) => x.id === 'd0000002');
  assert.deepEqual(o.changed, [{ item: 'Sourdough loaf', from: 6, to: 9 }, { item: 'Rye loaf', from: null, to: 2 }]);
});
test('a change needs a known action and a proper op id; an unclear answer says so', async () => {
  const op = crypto.randomUUID(), s = setup(), H = { 'x-owner-key': OWN };
  for (const b of [null, [], {}, { op_id: 'x', action: 'staff', body: {} }, { op_id: op, action: 'drop', body: {} }, { op_id: op, action: 'staff', body: [] }, { op_id: op, action: 'question', body: { answer: 'x'.repeat(7000) } }]) assert.equal((await s.go('/act', H, b)).status, 400);
  assert.deepEqual(s.calls, []); assert.equal(ACTIONS.length, 12);
  for (const act of [async () => { throw new Error('gone'); }, async () => ({ data: null, error: { message: 'x' } }), async () => ({ data: { http: 500, body: {} }, error: null })])
    assert.equal((await setup({ act }).go('/act', H, { op_id: op, action: 'staff', body: {} })).body.code, 'uncertain');
  assert.equal((await setup({ act: async () => ({ data: { http: 403, body: { ok: false } }, error: null }) }).go('/act', H, { op_id: op, action: 'staff', body: {} })).status, 409);   // a refused save isn't lost access
});
test('copied files still match where they came from', { skip: !existsSync(new URL('../../poppies-kitchen/src/days.mjs', import.meta.url)) && 'the private kitchen repo isn’t beside this one' }, () => {
  const kitchen = (p) => readFileSync(new URL('../../poppies-kitchen/' + p, import.meta.url), 'utf8'), body = (p) => file('supabase/functions/owner-home/' + p).replace(/^(\/\/ (COPIED|The owner page).*\n)+/, '');
  assert.equal(body('days.mjs'), kitchen('src/days.mjs').split('// ---- checking a schedule file')[0]); assert.equal(body('match.js'), kitchen('public/match.js'));
});
test('the owner check is the same code as the other owner functions', () => assert.equal(file('supabase/functions/owner-home/auth.ts'), file('supabase/functions/owner-cafe-lines/auth.ts')));
test('the staff app’s owner links open once, only after the server says it’s Josh, and never on a Home iPad', () => {
  const page = file('index.html');
  assert.match(page, /if \(JOSH_LINK\) \{ history\.replaceState\(null, "", location\.pathname\); if \(HOME\) JOSH_LINK = null; \}/);
  assert.match(page, /if \(go && OWNER_OK && OWNER\) setTimeout/);
  for (const [, k] of file('owner/index.html').matchAll(/#josh=([a-z]+)/g)) assert.match(page, new RegExp(`JOSH_LINKS = \\{.*\\b${k}:`));
});
