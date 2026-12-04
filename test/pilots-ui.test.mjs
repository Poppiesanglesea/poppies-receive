// Staff pilots (v27): This shift, short/damaged claims, Dench bread helper. Synthetic data; fake DOM, fetch and clock.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const flush = async () => { for (let i = 0; i < 6; i++) await new Promise(r => setImmediate(r)); };
const IN_PILOT = '2026-12-06T00:00:00Z', AFTER = '2026-12-19T02:00:00Z';

function page(routes, { owner = false, now = IN_PILOT } = {}) {
  const elements = new Map(), calls = [], clip = [];
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, disabled: false, dataset: {} }); return elements.get(id); };
  const T = new Date(now).getTime();
  class FakeDate extends Date { constructor(...a) { super(...(a.length ? a : [T])); } static now() { return T; } }
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : owner && k === 'pd_owner' ? 'e'.repeat(48) : null), setItem() {} },
    window: { scrollTo() {} }, navigator: { clipboard: { writeText: async t => { clip.push(t); } } },
    document: { getElementById: el, querySelector: () => null, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date: FakeDate, Math, JSON, Promise,
    crypto: { randomUUID: () => 'op-' + Math.random().toString(36).slice(2) },
    fetch: async (url, opts = {}) => {
      const path = url.replace(/^https:\/\/[^/]+\/functions\/v1\/[^/]+/, ''), body = opts.body ? JSON.parse(opts.body) : null;
      calls.push({ path, method: opts.method || 'GET', body });
      const r = await routes(path, body, calls);
      if (r === 'offline') throw new TypeError('Failed to fetch');
      return { ok: r[0] >= 200 && r[0] < 300, status: r[0], json: async () => r[1] };
    },
  });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  return { run, el, calls, clip, app: () => el('app').innerHTML, posts: () => calls.filter(c => c.method === 'POST') };
}
const DEFAULT = [200, { owner: false, items: [], cards: [], recent: [], months: [], staff: [] }];

// ---------- This shift
const SHIFT = { today: '2026-12-06', now: '2026-12-06T00:00:00Z', owner: false,
  counts_open: [{ task_id: 1, source_id: 'syn-1', supplier: 'Fresh Test', invoice_date: '2026-12-05', description: 'Kale bunch' }],
  counts_done: [{ task_id: 2, supplier: 'Fresh Test', description: 'Leeks', count: 12, status: 'done', by: 'Fern', at: '2026-12-05T22:00:00Z' },
                { task_id: 3, supplier: 'Fresh Test', description: 'New thing', count: 3, status: 'escalated', setup: 'automatic', by: 'Rach', at: '2026-12-05T22:30:00Z' }],
  tags_open: [{ task_id: 4, source_id: 'syn-1', supplier: 'Fresh Test', name: 'Apples' }], tags_done_today: 2,
  labels_ready: [{ receipt_id: 'r-1', kind: 'photo', supplier: 'Gift Test', department: 'Gift Store', at: '2026-12-05T21:00:00Z' }],
  low_on_order: [{ id: 7, name: 'Milk Test', supplier: 'Dairy Test', requested_by: 'Fern', status: 'on_order' }],
  low_open: [{ id: 8, name: 'Oats Test', requested_by: 'Rach', status: 'open' }],
  low_arrived_today: [{ id: 9, name: 'Rice Test', status: 'received' }],
  claims_open: [{ id: 5, supplier: 'Fresh Test', description: 'Pears', kind: 'short', qty_affected: 1, status: 'reported' }] };

test('home: "This shift" tile for staff; bread and claims buttons only for the owner', async () => {
  const s = page(async p => p === '/recent' ? [200, { owner: false, items: [] }] : DEFAULT);
  await s.run('homeScreen()'); await flush();
  assert.match(s.app(), /onclick="shiftScreen\(\)">This shift/);
  assert.doesNotMatch(s.el('own-needs').innerHTML, /bread/i);
  const o = page(async p => p === '/recent' ? [200, { owner: true, items: [] }] : p.startsWith('/owner-cafe') ? [200, []] : DEFAULT, { owner: true });
  await o.run('homeScreen()'); await flush();
  assert.match(o.el('own-needs').innerHTML, /breadScreen\(\)">Dench bread order/);
  assert.match(o.el('own-needs').innerHTML, /claimsScreen\(\)">supplier claims/);
});

test('this shift: built from live data, nothing to type, writes nothing', async () => {
  const a = page(async p => p === '/shift' ? [200, SHIFT] : DEFAULT);
  await a.run('shiftScreen()'); await flush();
  const h = a.app();
  assert.match(h, /nothing to type/);
  assert.doesNotMatch(h, /<input|<textarea/, 'no typing on the handover');
  assert.match(h, /Counts to do <span class="muted">\(1\)[\s\S]*Kale bunch[\s\S]*shiftOpen\(&quot;syn-1&quot;\)/);
  assert.match(h, /Shelf tags to change[\s\S]*Change tag: Apples/);
  assert.match(h, /Labels to print[\s\S]*In Square — print the label[\s\S]*itemsScreen\(&quot;r-1&quot;\)/);
  assert.match(h, /Running low — not ordered yet[\s\S]*Oats Test[\s\S]*asked by Rach/);
  assert.match(h, /Running low — on order[\s\S]*Milk Test[\s\S]*from Dairy Test — no need to add it again/);
  assert.match(h, /Supplier claims open[\s\S]*Pears — short 1/);
  assert.match(h, /Leeks: 12 counted by Fern/);
  assert.match(h, /New thing: 3 counted by Rach at [^<]* — new product, being set up automatically/);
  assert.match(h, /2 shelf tags changed/);
  assert.match(h, /Rice Test arrived/);
  assert.equal(a.posts().length, 0);
});
test('this shift: empty day and a failed load', async () => {
  const empty = { ...SHIFT, counts_open: [], counts_done: [], tags_open: [], tags_done_today: 0, labels_ready: [], low_on_order: [], low_open: [], low_arrived_today: [], claims_open: [] };
  const a = page(async p => p === '/shift' ? [200, empty] : DEFAULT);
  await a.run('shiftScreen()'); await flush();
  assert.match(a.app(), /Nothing waiting from deliveries or Running low/);
  assert.match(a.app(), /Nothing saved yet today/);
  const b = page(async p => p === '/shift' ? [500, { error: 'x' }] : DEFAULT);
  await b.run('shiftScreen()'); await flush();
  assert.match(b.app(), /Couldn&#39;t load this shift[\s\S]*shiftScreen\(\)">Try again/);
});

// ---------- claims
const INV = { source_id: 'syn-1', supplier: 'Fresh Test', invoice_number: 'F1', invoice_date: '2026-12-05', open_jobs: 0, owner: false,
  lines: [{ line_no: 1, description: 'Apples 10kg', qty: 4, unit: 'box', status: 'booked' }, { line_no: 2, description: 'Nothing', qty: 0, status: 'booked' }] };
const CLAIM = { id: 5, source_id: 'syn-1', line_no: 1, supplier: 'Fresh Test', invoice_number: 'F1', invoice_date: '2026-12-05', description: 'Apples 10kg',
  unit: 'box', invoiced_qty: 4, kind: 'short', qty_received: 3, qty_affected: 1, reported_by: 'Fern', status: 'reported', events: [{ action: 'report', note: 'box missing', by: 'Fern', at: '2026-12-06T00:00:00Z' }] };
function claimPage(onPost, opt = {}) {
  const state = { claims: opt.claims || [] };
  const a = page(async (p, b, calls) => {
    if (p === '/recent-deliveries/syn-1') return [200, { ...INV, owner: !!opt.owner }];
    if (p === '/claims' && !b) return [200, { owner: !!opt.owner, staff: ['Fern', 'Rach'], pilot: { open: opt.now !== AFTER }, claims: state.claims }];
    if (p.startsWith('/claims')) return onPost(p, b, state, calls);
    return DEFAULT;
  }, opt);
  return { ...a, state };
}
async function openForm(a) { await a.run("invoiceScreen('syn-1')"); await flush(); a.run("claimForm('syn-1', 1)"); await flush(); }
const fill = (a, rec, aff, note = '') => { a.el('cf-rec').value = rec; a.el('cf-aff').value = aff; a.el('cf-note').value = note; };

test('claims: the line button shows only during the pilot and only on lines with a quantity', async () => {
  const a = claimPage(() => [500, {}]);
  await a.run("invoiceScreen('syn-1')"); await flush();
  assert.equal((a.app().match(/Short\/damaged<\/button>/g) || []).length, 1);
  assert.match(a.app(), /claimForm\(&quot;syn-1&quot;, 1\)/);
  const late = claimPage(() => [500, {}], { now: AFTER });
  await late.run("invoiceScreen('syn-1')"); await flush();
  assert.doesNotMatch(late.app(), /Short\/damaged/);
});
test('claims: form checks kind, quantities and name before sending; short fills in the missing count', async () => {
  const a = claimPage(() => [500, {}]);
  await openForm(a);
  assert.match(a.app(), /Apples 10kg — invoiced <b>4 box/);
  assert.match(a.app(), /doesn't change stock, the invoice or Square/);
  a.run('claimSave()');
  assert.match(a.el('cf-msg').innerHTML, /Tap Short or Damaged first/);
  a.run("claimKind('short')"); fill(a, '4', '1'); a.run('claimSave()');
  assert.match(a.el('cf-msg').innerHTML, /Short means fewer than 4 arrived/);
  a.el('cf-aff').value = ''; a.el('cf-rec').value = '1'; a.run('claimAuto()');
  assert.equal(a.el('cf-aff').value, '3', 'missing = invoiced - arrived');
  a.el('cf-aff').value = '4'; a.run('claimSave()');
  assert.match(a.el('cf-msg').innerHTML, /Missing can be 1 to 3/);
  a.el('cf-aff').value = '3'; a.run('claimSave()');
  assert.match(a.el('cf-msg').innerHTML, /Tap your name first/);
  a.run("claimKind('damaged')"); fill(a, '4', '5'); a.run("claimBy('Fern')"); a.run('claimSave()');
  assert.match(a.el('cf-msg').innerHTML, /Damaged can be 1 to 4 \(no more than arrived\)/);
  assert.equal(a.posts().length, 0);
});
test('claims: an uncertain save keeps the answers and re-sends the same op_id; success opens the claims list', async () => {
  let n = 0;
  const a = claimPage((p, b, state) => { n++; if (n === 1) return [503, { ok: false, code: 'uncertain' }]; state.claims = [CLAIM]; return [200, { ok: true, claim: CLAIM }]; });
  await openForm(a);
  a.run("claimKind('short')"); a.run("claimBy('Fern')"); fill(a, '3', '1', 'box missing');
  await a.run('claimSave()'); await flush();
  assert.match(a.el('cf-msg').innerHTML, /couldn&#39;t confirm whether this was saved[\s\S]*won&#39;t be saved twice/);
  assert.equal(a.el('cf-rec').value, '3');
  await a.run('claimSave()'); await flush();
  const posts = a.posts();
  assert.equal(posts.length, 2);
  assert.equal(posts[0].body.op_id, posts[1].body.op_id, 'same op_id on retry');
  assert.deepEqual({ ...posts[1].body, op_id: 'x' }, { source_id: 'syn-1', line_no: 1, kind: 'short', qty_received: 3, qty_affected: 1, note: 'box missing', by: 'Fern', op_id: 'x' });
  assert.match(a.app(), /Saved\. Short 1 × Apples 10kg is reported for Josh/);
  assert.match(a.app(), /Short: 1 missing — 3 of 4 box arrived/);
  assert.match(a.app(), /box missing <span class="muted">— Fern, Sun, 6 Dec/, 'note dated by the Melbourne day (00:00 UTC = 11 am Sun)');
});
test('claims: already reported goes to the existing claim; a refusal shows the server message', async () => {
  const a = claimPage((p, b, state) => { state.claims = [CLAIM]; return [409, { ok: false, code: 'already_reported', error: 'This line is already reported as short.' }]; });
  await openForm(a);
  a.run("claimKind('short')"); a.run("claimBy('Rach')"); fill(a, '3', '1');
  await a.run('claimSave()'); await flush();
  assert.match(a.app(), /This line is already reported as short/);
  const b = claimPage(() => [409, { ok: false, code: 'pilot_closed', error: 'Short and damaged claims can be reported from 5 to 18 December.' }]);
  await openForm(b);
  b.run("claimKind('short')"); b.run("claimBy('Rach')"); fill(b, '3', '1');
  await b.run('claimSave()'); await flush();
  assert.match(b.el('cf-msg').innerHTML, /from 5 to 18 December/);
});
test('claims list: staff see no cost and no status buttons; notes need a name; owner sees value and must give evidence to close', async () => {
  const withCost = { ...CLAIM, affected_value_ex_gst: 30 };
  const s = claimPage((p, b) => [200, { ok: true, claim: { ...CLAIM, events: [...CLAIM.events, { action: 'note', note: b.note, by: b.by, at: '2026-12-06T01:00:00Z' }] } }], { claims: [CLAIM] });
  await s.run('claimsScreen()'); await flush();
  assert.doesNotMatch(s.app(), /ex GST|Close|Credit received|Replacement due/);
  assert.match(s.app(), /Trial 5–18 December/);
  s.el('cn-5').value = 'photo taken';
  s.run("claimAct(5, 'note')");
  assert.match(s.el('cm-5').innerHTML, /Who's adding this\?/);
  await s.run("CLAIM_BY(5, 'Rach')"); await flush();
  assert.equal(s.posts()[0].body.by, 'Rach');
  assert.match(s.app(), /Note added[\s\S]*photo taken/);
  const o = claimPage((p, b) => [200, { ok: true, claim: { ...withCost, status: b.action } }], { claims: [withCost], owner: true });
  await o.run('claimsScreen()'); await flush();
  assert.match(o.app(), /\$30\.00 ex GST \(only you see this; nothing is posted\)/);
  o.el('cn-5').value = '';
  o.run("claimAct(5, 'closed')");
  assert.match(o.el('cm-5').innerHTML, /Type the evidence first/);
  assert.equal(o.posts().length, 0);
  await o.run("claimAct(5, 'replacement_due')"); await flush();
  assert.deepEqual([o.posts()[0].body.action, o.posts()[0].body.by], ['replacement_due', 'Josh']);
  assert.match(o.app(), /Claim marked replacement due/);
});
test('claims list after the pilot: reporting closed message, open claims still there', async () => {
  const a = claimPage(() => [500, {}], { claims: [CLAIM], now: AFTER });
  await a.run('claimsScreen()'); await flush();
  assert.match(a.app(), /Reporting was open 5–18 December\. Open claims stay here until Josh closes them/);
  assert.match(a.app(), /Apples 10kg/);
});

// ---------- Dench bread helper
const BREAD = { supplier: 'Dench', weekday: 5, today: '2026-12-05', delivery_date: '2026-12-11', weeks: 8, future_ignored: 1, verified: 0, proxy: 5,
  weekdays: { 5: 5, 1: 2 }, schedule: { delivery_days: ['Fri'], standing_order: true, standing_order_note: 'Standing order for Friday' },
  deliveries: [1, 2, 3, 4, 5].map(i => ({ date: `2026-11-0${i}`, invoice_date: `2026-11-0${i}`, basis: 'invoice_date', invoice_number: 'I' + i })),
  products: [{ key: 'loaf a 800', name: 'Loaf A 800', variants: ['Loaf A 800'], present: 5, deliveries: 5, median: 4, min: 4, max: 6, suggested: 4,
               by_day: [4, 5, 4, 6, 4].map(q => ({ qty: q })), flags: [] },
             { key: 'gf seed loaf', name: 'GF SEED LOAF', variants: ['GF - SEED LOAF', 'GF SEED LOAF'], present: 1, deliveries: 5, median: 0, min: 0, max: 2, suggested: 0,
               by_day: [0, 0, 2, 0, 0].map(q => ({ qty: q })), flags: ['occasional', 'name_variants'] }],
  excluded: [{ description: 'Delivery', reason: 'delivery or fee', lines: 5 }, { description: 'Gingerbread Friends', reason: 'not bread', lines: 2 }],
  holidays: [] };
function breadPage(data = BREAD) {
  return page(async p => p.startsWith('/owner/bread-helper') ? [200, typeof data === 'function' ? data(p) : data] : DEFAULT, { owner: true });
}
test('bread: suggestions, disclosure of invoice-date proxy, standing order, exclusions; nothing sent', async () => {
  const a = breadPage();
  await a.run('breadScreen()'); await flush();
  const h = a.app();
  assert.equal(a.calls.find(c => c.path.startsWith('/owner/bread-helper')).path, '/owner/bread-helper?weekday=5');
  assert.match(h, /For delivery <b>[^<]*11 Dec[^<]*<\/b> — based on 5 Fri deliveries in the last 8 weeks/);
  assert.match(h, /Delivery dates are the invoice dates \(no delivery date is recorded for these 5 invoices\)/);
  assert.match(h, /not what sold/);
  assert.match(h, /1 invoice dated after today ignored/);
  assert.match(h, /Fri is a standing order \(Standing order for Friday\)/);
  assert.match(h, /Loaf A 800[\s\S]*4 5 4 6 4[\s\S]*4 <span class="muted">\(4–6\)/);
  assert.match(h, /GF SEED LOAF<div class="muted">on 1 of 5 · invoiced under more than one name/);
  assert.match(h, /Left out \(2\)[\s\S]*Delivery — delivery or fee[\s\S]*Gingerbread Friends — not bread/);
  assert.match(h, /Fri \(5\)[\s\S]*Mon \(2\)|Mon \(2\)[\s\S]*Fri \(5\)/);
  assert.match(h, /Nothing is sent/);
  assert.equal(a.posts().length, 0);
});
test('bread: left over, sold out early and typed quantity; copy text lists only quantities above 0', async () => {
  const a = breadPage();
  await a.run('breadScreen()'); await flush();
  a.run("breadSet('loaf a 800', 'left', '1')");
  assert.equal(a.el('bq-loaf_a_800').value, '3');
  a.run("breadSet('loaf a 800', 'sold', true)");
  assert.equal(a.el('bq-loaf_a_800').value, '4');
  a.run("breadSet('gf seed loaf', 'qty', '2')");
  await a.run('copyBread()');
  assert.equal(a.clip[0], 'Dench — for Fri, 11 Dec\n- 4 x Loaf A 800\n- 2 x GF SEED LOAF\n');
  a.run("breadSet('gf seed loaf', 'qty', '0')");
  assert.doesNotMatch(a.run('breadText()'), /SEED/);
  assert.equal(a.posts().length, 0);
});
test('bread: holiday review, few deliveries, and a weekday with no history', async () => {
  const hol = { ...BREAD, delivery_date: '2026-12-25', holidays: [{ name: 'Christmas Day', date: '2026-12-25' }, { name: 'Boxing Day', date: '2026-12-26' }] };
  const a = breadPage(hol);
  await a.run('breadScreen()'); await flush();
  assert.match(a.app(), /Holiday review:<\/b> Christmas Day \([^)]*25 Dec\), Boxing Day \([^)]*26 Dec\) within 3 days/);
  const few = { ...BREAD, weekday: 1, deliveries: BREAD.deliveries.slice(0, 2), proxy: 2, schedule: BREAD.schedule };
  const b = breadPage(few);
  await b.run('breadScreen(1)'); await flush();
  assert.match(b.app(), /Only 2 deliveries to go on/);
  assert.doesNotMatch(b.app(), /standing order/, 'Monday is not the standing-order day');
  const none = { ...BREAD, weekday: 3, deliveries: [], products: [], proxy: 0, excluded: [] };
  const c = breadPage(none);
  await c.run('breadScreen(3)'); await flush();
  assert.match(c.app(), /No Wed deliveries from Dench in the last 8 weeks — nothing to suggest/);
  assert.doesNotMatch(c.app(), /Copy order list/);
});
test('bread: load failure offers a retry', async () => {
  const a = page(async p => p.startsWith('/owner/bread-helper') ? [500, { error: 'x' }] : DEFAULT, { owner: true });
  await a.run('breadScreen()'); await flush();
  assert.match(a.app(), /Couldn&#39;t load the bread history[\s\S]*Try again/);
});
