// Customer enquiries (v39, 7 Dec 2026) on the Stock tab. Edge routes (enquiries.ts) and the page: the section under
// Running low, the add form (two kinds, optional customer details), step changes by any staff, Remove by the adder or
// Josh. Database rules: db/tests/run_customer_enquiries_local.sh.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';
import { enquiryRoute, ENQ_ROUTE } from '../supabase/functions/delivery-app/enquiries.ts';

const staff = async () => ['Fern', 'Rach'];
function stub(reply) {
  const calls = [];
  const rpc = async (fn, args) => { calls.push({ fn, args }); if (reply === 'throw') throw new Error('network'); return { data: reply, error: null }; };
  return { rpc, calls };
}
const go = (s, method, path, body, owner = false) => enquiryRoute(s.rpc, method, path, async () => body, staff, owner);
const OP = '11111111-2222-4333-8444-555555555555';
const E = (o) => ({ id: 7, kind: 'stocked', stock_item_id: 3, item: 'Honey 1kg', department: 'Grocer', qty: '2', customer_name: 'Sam', customer_phone: '0400 000 000',
  note: 'Raw one', status: 'open', created_by: 'Fern', created_at: '2026-12-07T22:00:00Z', status_by: null, status_at: null, running_low: 'open', op_body: { secret: 1 }, ...o });

test('edge: routes', () => {
  for (const p of ['/enquiries', '/enquiries/3/status', '/enquiries/3/remove']) assert.ok(ENQ_ROUTE.test(p), p);
  for (const p of ['/enquiries/x/status', '/enquiries/3/delete', '/enquiriesx']) assert.ok(!ENQ_ROUTE.test(p), p);
});

test('edge: GET lists open and finished, allowlisted, with staff names', async () => {
  const s = stub({ open: [E()], finished: [E({ id: 8, status: 'done' })] });
  const r = await go(s, 'GET', '/enquiries');
  assert.equal(r.status, 200); assert.deepEqual(r.body.staff, ['Fern', 'Rach']);
  assert.equal(r.body.open[0].customer_phone, '0400 000 000'); assert.equal(r.body.finished[0].status, 'done');
  assert.equal(JSON.stringify(r.body).includes('op_body'), false);
  assert.equal((await go(stub('throw'), 'GET', '/enquiries')).status, 500);
});

test('edge: POST add validates and sends only known fields', async () => {
  let s = stub({ http: 200, body: { ok: true, enquiry: E(), running_low: 'added' } });
  let r = await go(s, 'POST', '/enquiries', { op_id: OP, by: 'Fern', kind: 'stocked', stock_item_id: 3, qty: ' 2 ', customer_name: 'Sam', customer_phone: '0400 000 000', note: '', extra: 'x' });
  assert.equal(r.status, 200); assert.equal(r.body.running_low, 'added');
  assert.deepEqual(s.calls, [{ fn: 'customer_enquiry_add', args: { p_op_id: OP.toLowerCase(), p_body: { kind: 'stocked', stock_item_id: 3, qty: '2', customer_name: 'Sam', customer_phone: '0400 000 000' }, p_by: 'Fern', p_owner: false } }]);
  s = stub({ http: 200, body: { ok: true, enquiry: E({ kind: 'source', stock_item_id: null, item: 'Blue pot' }) } });
  r = await go(s, 'POST', '/enquiries', { op_id: OP, by: 'Rach', kind: 'source', item_text: ' Blue pot ' });
  assert.deepEqual(s.calls[0].args.p_body, { kind: 'source', item_text: 'Blue pot' });
  const bad = async (b, owner = false) => (await go(stub({ http: 200, body: { ok: true } }), 'POST', '/enquiries', { op_id: OP, by: 'Fern', kind: 'source', item_text: 'x', ...b }, owner)).status;
  assert.equal(await bad({ op_id: 'nope' }), 400);
  assert.equal(await bad({ by: 'Nobody' }), 400);
  assert.equal(await bad({ by: 'Josh' }), 400);
  assert.equal(await bad({ by: 'Josh' }, true), 200);
  assert.equal(await bad({ kind: 'other' }), 400);
  assert.equal(await bad({ item_text: '   ' }), 400);
  assert.equal(await bad({ kind: 'stocked' }), 400);
  assert.equal(await bad({ customer_phone: 'call me' }), 400);
  assert.equal(await bad({ customer_phone: '123' }), 400);
  assert.equal(await bad({ note: 'x'.repeat(301) }), 400);
  assert.equal((await go(stub('throw'), 'POST', '/enquiries', { op_id: OP, by: 'Fern', kind: 'source', item_text: 'x' })).status, 503);
});

test('edge: status and remove pass the name and owner flag; refusals mapped', async () => {
  let s = stub({ http: 200, body: { ok: true, enquiry: E({ status: 'arrived', status_by: 'Rach' }) } });
  let r = await go(s, 'POST', '/enquiries/7/status', { by: 'Rach', status: 'arrived' });
  assert.deepEqual(s.calls, [{ fn: 'customer_enquiry_set_status', args: { p_id: 7, p_status: 'arrived', p_by: 'Rach', p_owner: false } }]);
  assert.equal(r.body.enquiry.status, 'arrived');
  assert.equal((await go(stub({}), 'POST', '/enquiries/7/status', { by: 'Rach', status: 'lost' })).status, 400);
  s = stub({ http: 403, body: { ok: false, code: 'not_yours', error: 'Only Fern or Josh can remove this.' } });
  r = await go(s, 'POST', '/enquiries/7/remove', { by: 'Rach' });
  assert.equal(r.status, 403); assert.equal(r.body.code, 'not_yours');
  s = stub({ http: 200, body: { ok: true, removed_by: 'Josh' } });
  r = await go(s, 'POST', '/enquiries/7/remove', {}, true);
  assert.deepEqual(s.calls[0].args, { p_id: 7, p_by: 'Josh', p_owner: true });
  assert.equal((await go(stub('throw'), 'POST', '/enquiries/7/remove', { by: 'Fern' })).status, 503);
  assert.equal((await go(stub({}), 'GET', '/enquiries/7/remove')).status, 405);
});

// ---- page
const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const flush = async () => { for (let i = 0; i < 6; i++) await new Promise(r => setImmediate(r)); };
function page(routes, { owner = false } = {}) {
  const elements = new Map(), calls = [];
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, disabled: false, dataset: {} }); return elements.get(id); };
  const T = new Date('2026-12-07T22:15:00Z').getTime();
  class FakeDate extends Date { constructor(...a) { super(...(a.length ? a : [T])); } static now() { return T; } }
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : owner && k === 'pd_owner' ? 'e'.repeat(48) : null), setItem() {} },
    window: { scrollTo() {} }, navigator: {},
    document: { getElementById: el, querySelector: () => null, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date: FakeDate, Math, JSON, Promise,
    crypto: { randomUUID: () => 'op-' + Math.random().toString(36).slice(2) },
    fetch: async (url, opts = {}) => {
      const path = url.replace(/^https:\/\/[^/]+\/functions\/v1\/[^/]+/, ''), body = opts.body ? JSON.parse(opts.body) : null;
      calls.push({ path, method: opts.method || 'GET', body });
      const r = await routes(path, body);
      return { ok: r[0] >= 200 && r[0] < 300, status: r[0], json: async () => r[1] };
    },
  });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  return { run, el, app: () => el('app').innerHTML, posts: () => calls.filter(c => c.method === 'POST') };
}
const LIST = (owner = false) => ({ ok: true, owner, staff: ['Fern', 'Rach'], open: [E(), E({ id: 9, kind: 'source', stock_item_id: null, item: 'Blue pot', qty: null, customer_name: null, customer_phone: null, note: null, created_by: 'Rach', running_low: null })], finished: [E({ id: 10, status: 'done', status_by: 'Fern', status_at: '2026-12-07T23:00:00Z' })] });
function shop(onPost, owner = false) {
  return page(async (p, b) => {
    if (p === '/enquiries' && !b) return [200, LIST(owner)];
    if (p === '/order-requests') return [200, { owner, staff: ['Fern', 'Rach'], requests: [] }];
    if (p.startsWith('/order-items/search')) return [200, [{ stock_item_id: 3, name: 'Honey 1kg', department: 'Grocer' }]];
    if (b) return onPost(p, b);
    return [200, { owner, items: [], cards: [], recent: [], months: [], staff: ['Fern', 'Rach'], open: [], done_today: [] }];
  }, { owner });
}

test('page: Stock tab shows Customer enquiries under Running low with steps, phone link and finished folded', async () => {
  const p = shop(() => [500, {}]);
  await flush();
  p.run('lowScreen()'); await flush();
  assert.match(p.app(), /Running low[\s\S]*Customer enquiries[\s\S]*Add customer enquiry/);
  const l = p.el('enqlist').innerHTML;
  assert.match(l, /Honey 1kg<\/b> × 2/); assert.match(l, /href="tel:0400000000"/); assert.match(l, /On Running low/);
  assert.match(l, /enqAsk\(7,'on_order'\)">On order/); assert.match(l, /enqAsk\(7,'cant_get'\)/); assert.match(l, /enqAsk\(7,'remove'\)/);
  assert.match(l, /No customer details/); assert.match(l, /Finished in the last 2 weeks \(1\)/);
});

test('page: add a stocked enquiry: search, pick, optional details, tap name; posts once, same op_id on retry', async () => {
  let n = 0;
  const p = shop((path, b) => { n++; return path === '/enquiries' ? (n === 1 ? [503, { ok: false, code: 'uncertain' }] : [200, { ok: true, running_low: 'added', enquiry: E() }]) : [500, {}]; });
  await flush();
  p.run('lowScreen()'); await flush();
  p.run('enqForm()');
  assert.match(p.app(), /Order an item we stock/); assert.match(p.app(), /Find something new/); assert.doesNotMatch(p.app(), /Tap your name/);
  p.run("enqKind('stocked')");
  p.el('ef-q').value = 'hon'; p.run('enqSearch()'); await flush();
  assert.match(p.el('ef-res').innerHTML, /enqItem\(0\)/);
  p.run('enqItem(0)');
  assert.match(p.app(), /Honey 1kg/); assert.match(p.app(), /never on Running low/);
  p.el('ef-qty').value = '2'; p.el('ef-name').value = 'Sam'; p.el('ef-phone').value = '0400 000 000'; p.el('ef-note').value = '';
  p.run('enqSave(0)'); await flush();
  assert.match(p.el('ef-msg').innerHTML, /Tap <b>Fern<\/b> again/);
  p.run('enqSave(0)'); await flush();
  const posts = p.posts();
  assert.equal(posts.length, 2); assert.equal(posts[0].body.op_id, posts[1].body.op_id);
  assert.deepEqual({ ...posts[1].body, op_id: null }, { op_id: null, by: 'Fern', kind: 'stocked', stock_item_id: 3, qty: '2', customer_name: 'Sam', customer_phone: '0400 000 000' });
  assert.match(p.app(), /Enquiry saved\. The item is on Running low for Josh too\./);
});

test('page: something new needs its words; a bad phone is caught before sending', async () => {
  const p = shop(() => [200, { ok: true, enquiry: E() }]);
  await flush();
  p.run('lowScreen()'); await flush();
  p.run('enqForm()'); p.run("enqKind('source')");
  p.el('ef-text').value = '  '; p.run('enqSave(1)'); await flush();
  assert.match(p.el('ef-msg').innerHTML, /Type what the customer is after/);
  p.el('ef-text').value = 'Blue pot'; p.el('ef-phone').value = 'ring me'; p.run('enqSave(1)'); await flush();
  assert.match(p.el('ef-msg').innerHTML, /Check the phone number/);
  assert.equal(p.posts().length, 0);
  p.el('ef-phone').value = ''; p.run('enqSave(1)'); await flush();
  assert.deepEqual({ ...p.posts()[0].body, op_id: null }, { op_id: null, by: 'Rach', kind: 'source', item_text: 'Blue pot' });
});

test('page: any staff can move a step; Remove offers only the adder (and Josh on the owner key)', async () => {
  let p = shop((path, b) => path === '/enquiries/7/status' ? [200, { ok: true, enquiry: E({ status: b.status }) }] : [500, {}]);
  await flush();
  p.run('lowScreen()'); await flush();
  p.run("enqAsk(7,'on_order')");
  assert.match(p.app(), /Mark as On order\?/); assert.match(p.app(), /enqDo\(1\)">Rach</);
  p.run('enqDo(1)'); await flush();
  assert.deepEqual(p.posts().map(c => [c.path, c.body]), [['/enquiries/7/status', { by: 'Rach', status: 'on_order' }]]);
  assert.match(p.app(), /Marked as On order\./);
  p.run("enqAsk(7,'remove')");
  assert.match(p.app(), /Remove this enquiry\?/); assert.match(p.app(), /enqDo\(0\)">Fern</); assert.doesNotMatch(p.app(), />Rach</);
  assert.match(p.app(), /stays on Running low/);
  p = shop((path, b) => path === '/enquiries/9/remove' ? [200, { ok: true, removed_by: b.by }] : [500, {}], true);
  await flush();
  p.run('lowScreen()'); await flush();
  p.run("enqAsk(9,'remove')");
  assert.match(p.app(), /enqDo\(0\)">Josh</); assert.match(p.app(), /enqDo\(1\)">Rach</); assert.doesNotMatch(p.app(), />Fern</);
  p.run('enqDo(0)'); await flush();
  assert.deepEqual(p.posts().map(c => [c.path, c.body]), [['/enquiries/9/remove', { by: 'Josh' }]]);
  assert.match(p.app(), /Enquiry removed\./);
});
