// Supplier claims entry (5 Dec 2026): a clear "Report short or damaged delivery" action from the claims list (and This
// shift) to Recent deliveries, with who reports and who tracks. Cutoff, department buttons and evidence rules unchanged.
// Synthetic data; fake DOM, fetch and clock (same harness as pilots-ui.test.mjs).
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

const RD = { recent: [{ kind: 'invoice', id: 'syn-1', supplier: 'Fresh Test', depts: ['Grocer'], date: '2026-12-05', lines: 2 },
                      { kind: 'invoice', id: 'syn-2', supplier: 'Garden Test', depts: ['Garden'], date: '2026-12-04', lines: 1 }], months: [] };
function fullPage(opt = {}) {
  return page(async (p, b) => {
    if (p === '/recent-deliveries') return [200, RD];
    if (p === '/recent-deliveries/syn-1') return [200, INV];
    if (p === '/recent-deliveries/syn-3') return [200, { ...INV, source_id: 'syn-3', lines: [{ line_no: 1, description: 'Freight', qty: 0, status: 'not_booked' }] }];
    if (p === '/claims' && !b) return [200, { owner: false, staff: ['Fern', 'Rach'], pilot: { from: '2026-12-05', to: '2026-12-18', open: opt.now !== AFTER }, claims: [CLAIM] }];
    if (p === '/shift') return [200, SHIFT];
    return DEFAULT;
  }, opt);
}

test('claims list during the pilot: explains who reports and who tracks; one clear Report action', async () => {
  const a = fullPage();
  await a.run('claimsScreen()'); await flush();
  const h = a.app();
  assert.match(h, /Staff report a short or damaged delivery against the invoice line it came on\. Josh then follows it up with the supplier and tracks the credit or replacement here\./);
  assert.match(h, /<button class="primary" onclick="claimReport\(\)">Report short or damaged delivery<\/button>/);
  assert.match(h, /Trial 5–18 December\. Opens Recent deliveries: tap the delivery, then <b>Short\/damaged<\/b> on the line\./);
  assert.match(h, /Apples 10kg/);
  assert.equal(a.posts().length, 0);
});

test('Report action: opens Deliveries with a how-to banner over Recent deliveries; department buttons still filter', async () => {
  const a = fullPage();
  await a.run('claimsScreen()'); await flush();
  await a.run('claimReport()'); await flush();
  assert.equal(a.run('TAB'), 'deliveries');
  const h = a.app();
  assert.match(h, /id="claim-pick"[\s\S]*In <b>Recent deliveries<\/b> below, tap the delivery it came on, then tap <b>Short\/damaged<\/b> on that line\. Josh then tracks the credit or replacement/);
  assert.match(h, /claimPickOff\(\)">Cancel/);
  assert.match(h, /id="rd-head">Recent deliveries/);
  assert.match(a.el('recent').innerHTML, /Fresh Test[\s\S]*Garden Test/);
  a.run("RD.dept='Garden'"); a.run('drawRecent()');
  assert.doesNotMatch(a.el('recent').innerHTML, /Fresh Test/);
  assert.match(a.el('recent').innerHTML, /Garden Test/);
  a.run("RD.dept='All'");
});

test('Report action: the invoice says which button to tap; a delivery with nothing to claim says so', async () => {
  const a = fullPage();
  await a.run('claimReport()'); await flush();
  await a.run("invoiceScreen('syn-1')"); await flush();
  assert.match(a.app(), /Tap <b>Short\/damaged<\/b> on the line that was short or damaged\./);
  assert.equal((a.app().match(/Short\/damaged<\/button>/g) || []).length, 1, 'only lines with a quantity, as before');
  await a.run("invoiceScreen('syn-3')"); await flush();
  assert.match(a.app(), /This delivery has no lines to report against/);
  assert.doesNotMatch(a.app(), /Short\/damaged<\/button>/);
});

test('Report action ends on Cancel, on another tab, and on the claims list; invoices then look as before', async () => {
  const a = fullPage();
  await a.run('claimReport()'); await flush();
  await a.run('claimPickOff()'); await flush();
  assert.doesNotMatch(a.app(), /id="claim-pick"/);
  assert.equal(a.run('TAB'), 'deliveries');
  await a.run('claimReport()'); await flush();
  await a.run('goTab("today")'); await flush();
  assert.equal(a.run('CLAIM_PICK'), false);
  await a.run('claimReport()'); await flush();
  await a.run('claimsScreen()'); await flush();
  assert.equal(a.run('CLAIM_PICK'), false);
  await a.run("invoiceScreen('syn-1')"); await flush();
  assert.doesNotMatch(a.app(), /on the line that was short or damaged/);
  assert.match(a.app(), /Short\/damaged<\/button>/, 'the line button itself is unchanged');
});

test('Report action: a saved claim ends it and lands on the claims list', async () => {
  const a = claimPage((p, b, state) => { state.claims = [CLAIM]; return [200, { ok: true, claim: CLAIM }]; });
  await a.run('claimReport()'); await flush();
  await openForm(a);
  a.run("claimKind('short')"); a.run("claimBy('Fern')"); fill(a, '3', '1');
  await a.run('claimSave()'); await flush();
  assert.equal(a.run('CLAIM_PICK'), false);
  assert.match(a.app(), /Saved\. Short 1 × Apples 10kg is reported for Josh/);
});

test('after the cutoff: no Report action anywhere, no banner, no line buttons; open claims and evidence rules stay', async () => {
  const a = fullPage({ now: AFTER });
  await a.run('claimsScreen()'); await flush();
  assert.doesNotMatch(a.app(), /claimReport\(\)/);
  assert.match(a.app(), /Reporting was open 5–18 December\. Open claims stay here until Josh closes them/);
  assert.match(a.app(), /Josh then follows it up with the supplier and tracks the credit or replacement/);
  await a.run('claimReport()'); await flush();   // a stale button from before midnight
  assert.doesNotMatch(a.app(), /id="claim-pick"/);
  await a.run("invoiceScreen('syn-1')"); await flush();
  assert.doesNotMatch(a.app(), /Short\/damaged|on the line that was short/);
  await a.run('shiftScreen()'); await flush();
  assert.doesNotMatch(a.app(), /claimReport\(\)/);
  const o = claimPage(() => [500, {}], { claims: [CLAIM], owner: true, now: AFTER });
  await o.run('claimsScreen()'); await flush();
  o.el('cn-5').value = ''; o.run("claimAct(5, 'closed')");
  assert.match(o.el('cm-5').innerHTML, /Type the evidence first/);
  assert.equal(o.posts().length, 0);
});

test('server says the pilot is closed: no Report action even if the iPad clock is inside it', async () => {
  const a = page(async (p, b) => p === '/claims' && !b ? [200, { owner: false, staff: [], pilot: { open: false }, claims: [] }] : DEFAULT);
  await a.run('claimsScreen()'); await flush();
  assert.doesNotMatch(a.app(), /claimReport\(\)/);
  assert.match(a.app(), /Reporting was open/);
});

test('This shift: claims section says Josh is following up, with Report and See claims', async () => {
  const a = fullPage();
  await a.run('shiftScreen()'); await flush();
  const h = a.app();
  assert.match(h, /Supplier claims — Josh is following up <span class="muted">\(1\)[\s\S]*Pears — short 1/);
  assert.match(h, /Short or damaged lines reported against an invoice\. Josh tracks the credit or replacement/);
  assert.match(h, /claimsScreen\(\)">See claims/);
  assert.match(h, /onclick="claimReport\(\)">Report short or damaged delivery/);
  assert.doesNotMatch(h, /<input|<textarea/, 'still nothing to type on the handover');
});
