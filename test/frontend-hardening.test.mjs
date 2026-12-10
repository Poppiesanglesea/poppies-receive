// Frontend hardening (4 Dec 2026): count set-up guidance, resilient count saves, per-unit checks, Running low inline
// uncertainty, owner café grouping and one-off lines. Synthetic data; fake DOM and fetch (no network).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const flush = () => new Promise(r => setImmediate(r));

function page(routes, { owner = false, checked = null } = {}) {
  const elements = new Map(), calls = [], box = { checked };
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, disabled: false, dataset: {}, className: '' }); return elements.get(id); };
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : owner && k === 'pd_owner' ? 'e'.repeat(48) : null), setItem() {} },
    window: { scrollTo() {} }, navigator: {},
    document: { getElementById: el, querySelector: () => box.checked, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise,
    crypto: { randomUUID: () => 'op-' + Math.random().toString(36).slice(2) },
    fetch: async (url, opts = {}) => {
      const path = url.replace(/^https:\/\/[^/]+\/functions\/v1\/[^/]+/, ''), body = opts.body ? JSON.parse(opts.body) : null;
      calls.push({ url, path, method: opts.method || 'GET', body, inline: 'inline' in opts });
      const r = await routes(path, body, calls);
      if (r === 'offline') throw new TypeError('Failed to fetch');
      const [status, json] = r;
      return { ok: status >= 200 && status < 300, status, json: async () => json };
    },
  });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  return { run, el, calls, box, app: () => el('app').innerHTML, posts: () => calls.filter(c => c.method === 'POST') };
}

// ---------- count jobs
const KG = { id: 11, kind: 'count', status: 'open', info: { description: 'Beans Green Round', qty: 0.5, unit: 'Kg', unit_price: 9.5 },
  candidates: [{ stock_item_id: 1, name: 'Beans green', count_unit: 'kg', last_count: 1 }] };
const BUNCH = { id: 12, kind: 'count', status: 'open', info: { description: 'Kale Tuscan', qty: 5, unit: 'Bunch', unit_price: 2.8 },
  candidates: [{ stock_item_id: 2, name: 'Kale', count_unit: 'bunch', last_count: 1 }] };
const SUNDRY = { id: 13, kind: 'count', status: 'open', info: { description: 'Sundry Fruit Sundry', qty: 5, unit: 'bunch', unit_price: 4 }, candidates: [] };
const BOX = { id: 14, kind: 'count', status: 'open', info: { description: 'Leeks DEC', qty: 1, unit: 'DEC', unit_price: 60 },
  candidates: [{ stock_item_id: 4, name: 'Leeks', count_unit: 'each', last_count: 36 }] };
const card = (tasks) => ({ source_id: 'syn-1', supplier: 'Synthetic', invoice_number: 'T1', invoice_date: '2026-12-04', tasks, boxes: [] });
function countPage(tasks, onCount, extra = {}) {
  const state = { tasks: structuredClone(tasks) };
  const a = page(async (p, b, calls) => {
    if (p === '/deliveries') return [200, { owner: false, staff: ['Fern', 'Rach'], cards: [card(state.tasks)] }];
    const m = p.match(/^\/tasks\/(\d+)\/count$/);
    if (m) return onCount(Number(m[1]), b, state);
    return [200, { owner: false, items: [], cards: [], recent: [], months: [], staff: [] }];
  }, extra);
  return { ...a, state };
}
const radio = (value, unit, last) => ({ value: String(value), dataset: { unit, last: last == null ? '' : String(last) } });
async function openDelivery(a) { await a.run('fetchDeliveries()'); a.run("deliveryScreen('syn-1'); WHO='Fern'"); }
const done = (state, id, b, extra = {}) => { const t = state.tasks.find(x => x.id === id); Object.assign(t, { status: b.stock_item_id ? 'done' : 'escalated', done_by: b.by, answer: { count: b.count, note: b.note, ...extra } }); };

test('escalated rows: automatic, manual and older (unknown) set-up each get their own guidance', async () => {
  const a = countPage([{ ...SUNDRY, status: 'escalated', done_by: 'Fern', answer: { count: 1, note: 'unit: bunch', setup: 'automatic' } },
    { ...BOX, id: 15, status: 'escalated', done_by: 'Rach', answer: { count: 30, note: 'unit: each', setup: 'manual' } },
    { ...BOX, id: 16, status: 'escalated', done_by: 'Rach', answer: { count: 30, note: 'unit: each' } }], () => [200, {}]);
  await openDelivery(a);
  const h = a.app();
  assert.match(h, /being set up automatically\. Follow it under this delivery in Recent deliveries on Deliveries/);
  assert.match(h, /Josh will set it up\. Don't put out a tag yet\./);
  assert.match(h, /Don't put out a tag until this product shows under this delivery in Recent deliveries/);
  assert.doesNotMatch(h, /sent for set-up/, 'older counts: neutral wording only');
  assert.match(h, /1 bunch per bunch, counted by Fern/, 'per-unit wording, not "per box", on a bunch line');
});

test('a new-product save follows the set-up the back end reports (reply or stored task), neutral when unknown', async () => {
  for (const [setup, expect] of [['automatic', /being set up automatically/], ['manual', /Josh will set it up/], [null, /Don't put out a tag until this product shows/]]) {
    const a = countPage([BOX], (id, b, st) => { done(st, id, b, setup ? { setup } : {}); return [200, { ok: true }]; }, { checked: radio('', '', null) });
    await openDelivery(a);
    a.el('n14').value = '30'; a.el('us14').value = 'each';
    a.run('saveCount(14)');                       // confirm "None of these" (products are listed)
    await a.run('saveCount(14)');
    await flush();
    assert.match(a.app(), expect, String(setup));
    assert.doesNotMatch(a.app(), setup === 'automatic' ? /Josh will set it up/ : /set up automatically/);
  }
});

test('false escalation guard: "None of these" needs a second tap when products are listed or the line is a one-off', async () => {
  const a = countPage([SUNDRY], (id, b, st) => { done(st, id, b); return [200, { ok: true }]; }, { checked: radio('', '', null) });
  await openDelivery(a);
  a.el('n13').value = '1'; a.el('us13').value = 'bunch';
  a.run('saveCount(13)');
  assert.equal(a.posts().length, 0);
  assert.match(a.el('cm13').innerHTML, /one-off line \(Sundry Fruit Sundry\)/);
  await a.run('saveCount(13)');
  assert.equal(a.posts().length, 1);
});

test('per-unit check: a per-kg or per-bunch line counted in its own unit asks to confirm anything but 1', async () => {
  for (const [task, r, n, re] of [[KG, radio(1, 'kg', 1), '0.5', /charged per kg.*not the 0\.5 on the invoice/], [BUNCH, radio(2, 'bunch', 1), '5', /charged per bunch.*not the 5 on the invoice/]]) {
    const a = countPage([task], (id, b, st) => { done(st, id, b); return [200, { ok: true }]; }, { checked: r });
    await openDelivery(a);
    a.el('n' + task.id).value = n;
    a.run(`saveCount(${task.id})`);
    assert.equal(a.posts().length, 0);
    assert.match(a.el('cm' + task.id).innerHTML.replace(/<[^>]+>/g, ''), re);
    await a.run(`saveCount(${task.id})`);
    assert.equal(a.posts()[0].body.count, Number(n), 'confirmed value is sent as typed');
    // 1 is sent straight away
    const b = countPage([task], (id, bb, st) => { done(st, id, bb); return [200, { ok: true }]; }, { checked: r });
    await openDelivery(b);
    b.el('n' + task.id).value = '1';
    await b.run(`saveCount(${task.id})`);
    assert.equal(b.posts().length, 1);
  }
});

test('validation messages name the unit; a box line still asks about one box', async () => {
  for (const [task, r, re] of [[KG, radio(1, 'kg', 1), /amount for 1 kg/], [BUNCH, radio(2, 'bunch', 1), /in each bunch/], [BOX, radio(4, 'each', 36), /in one box/]]) {
    const a = countPage([task], () => [200, { ok: true }], { checked: r });
    await openDelivery(a);
    a.el('n' + task.id).value = '';
    a.run(`saveCount(${task.id})`);
    assert.match(a.el('cm' + task.id).innerHTML, re);
  }
  const a = countPage([BOX], () => [200, { ok: true }], { checked: radio(4, 'each', 36) });
  await openDelivery(a);
  a.el('n14').value = '12';
  a.run('saveCount(14)');
  assert.match(a.el('cm14').innerHTML, /Last time this had 36 per box/);
});

test('a refused save keeps the answers and says so; nothing is lost on the redraw', async () => {
  const a = countPage([BOX], () => [400, { ok: false, error: 'Synthetic refusal.' }], { checked: radio(4, 'each', 36) });
  await openDelivery(a);
  a.el('n14').value = '36';
  await a.run('saveCount(14)');
  assert.match(a.app(), /Synthetic refusal/);
  assert.deepEqual(JSON.parse(a.run('JSON.stringify({v: COUNT_DRAFT[14].value, n: COUNT_DRAFT[14].n})')), { v: '4', n: '36' });
});

test('uncertain reply: re-reads the delivery; already saved -> shows the saved result; still open -> keep answers, one send', async () => {
  // saved on the server, reply lost
  let a = countPage([BOX], (id, b, st) => { done(st, id, b); return 'offline'; }, { checked: radio(4, 'each', 36) });
  await openDelivery(a);
  a.el('n14').value = '36';
  await a.run('saveCount(14)');
  assert.match(a.app(), /Saved \(checked after a connection problem\)\. Matched: 36 per box, counted by Fern\. Stock booked/);
  assert.equal(a.run('COUNT_DRAFT[14]'), undefined);
  assert.equal(a.posts().length, 1);
  // not saved: 502, task still open
  a = countPage([BOX], () => [503, { error: 'The app can\'t reach its settings right now.' }], { checked: radio(4, 'each', 36) });
  await openDelivery(a);
  a.el('n14').value = '36';
  await a.run('saveCount(14)');
  assert.match(a.app(), /Not saved yet — the connection dropped\. Your answers are still here: tap Save count again\./);
  assert.equal(a.run('COUNT_DRAFT[14].n'), '36');
  assert.equal(a.posts().length, 1, 'no automatic resend');
  assert.equal(a.el('busy').innerHTML, '', 'the 503 banner is not shown on top of the inline message');
});

test('a late count reply never redraws a screen the user has left', async () => {
  let release;
  const a = countPage([BOX], (id, b, st) => new Promise(r => { release = () => { done(st, id, b); r([200, { ok: true }]); }; }), { checked: radio(4, 'each', 36) });
  await openDelivery(a);
  a.el('n14').value = '36';
  const saving = a.run('saveCount(14)');
  await flush();
  await a.run('pricesScreen()');
  const before = a.app();
  release();
  await saving;
  assert.equal(a.app(), before);
});

// ---------- Running low
test('Running low: an uncertain save shows one inline message naming the same name, and no top banner', async () => {
  let n = 0;
  const a = page(async (p, b) => {
    if (p === '/order-requests' && !b) return [200, { owner: false, staff: ['Fern', 'Rach'], requests: [] }];
    if (b) return ++n === 1 ? [503, { ok: false, code: 'uncertain', error: 'Not confirmed.' }] : 'offline';
    return [200, { owner: false, items: [], cards: [], recent: [], months: [], staff: [] }];
  });
  await a.run('lowScreen()');
  a.el('lowq').value = 'Paper bags';
  a.run('lowPick(-1)');
  await a.run('lowSave(1)');
  assert.match(a.el('low-msg').innerHTML, /couldn't confirm whether this was saved\. Tap <b>Rach<\/b> again — it won't be added twice/);
  assert.equal(a.el('busy').innerHTML, '', 'no second, top-of-page message');
  await a.run('lowSave(1)');
  assert.match(a.el('low-msg').innerHTML, /No connection — this wasn't confirmed\. Tap <b>Rach<\/b> again/);
  assert.equal(a.posts()[0].body.op_id, a.posts()[1].body.op_id);
});

// ---------- owner café lines
const CAFE = { cards: [
  { source_id: 'c1', supplier: 'Dairy Co', invoice_number: '901', invoice_date: '2026-12-01', open: 2, lines: [
    { id: 1, description: 'Milk Full Cream 2L', qty: 6, unit: 'Each', unit_price: 3.1, status: 'open' },
    { id: 2, description: 'Sundry Items', qty: 1, unit: 'Each', unit_price: 12, status: 'open' } ] },
  { source_id: 'c2', supplier: 'Dairy Co', invoice_number: '915', invoice_date: '2026-12-03', open: 2, lines: [
    { id: 3, description: 'milk full  cream 2L [UNRESOLVED UNIT: crate]', qty: 1, unit: 'Crate', unit_price: 18.6, status: 'open' },
    { id: 4, description: 'Sundry Items', qty: 1, unit: 'Each', unit_price: 9, status: 'open' } ] },
  { source_id: 'c3', supplier: 'Other Co', invoice_number: '77', invoice_date: '2026-12-02', open: 1, lines: [
    { id: 5, description: 'Milk Full Cream 2L', qty: 6, unit: 'Each', unit_price: 3.1, status: 'open' } ] } ] };
function cafePage(preview) {
  return page(async (p, b) => {
    if (p === '/owner/cafe-lines') return [200, structuredClone(CAFE)];
    if (p.startsWith('/owner/cafe-lines/suggest')) return [200, {}];
    if (/\/preview$/.test(p)) return preview(p, b);
    if (/\/map$/.test(p)) return [200, { ok: true, stock_item: 'Milk', count_per_invoice_unit: b.count_per_invoice_unit, lines_booked: 1 }];
    return [200, { owner: true, items: [], cards: [], recent: [], months: [], staff: [] }];
  }, { owner: true });
}

test('café: repeated supplier+words come first with invoices and pack checks; one-offs and other suppliers never grouped', async () => {
  const a = cafePage(() => [200, { ok: true, would_book: [] }]);
  await a.run('cafeScreen()');
  const h = a.app();
  assert.match(h, /Waiting on more than one invoice/);
  assert.match(h, /Milk Full Cream 2L<\/b> · Dairy Co<br><span class="muted">2 lines on 2 invoices: #915 Thu, 3 Dec, #901 Tue, 1 Dec/);
  assert.match(h, /Units differ \(each, crate\)/);
  assert.match(h, /Price per unit varies \$3\.10–\$18\.60/);
  const groups = JSON.parse(a.run('JSON.stringify(cafeRepeats().map(g => [g.supplier, g.description, g.lines.length]))'));
  assert.deepEqual(groups, [['Dairy Co', 'Milk Full Cream 2L', 2]], 'Sundry on two invoices is not grouped; Other Co is separate');
});

test('café one-off line: "this delivery only", no match words, one_off booking, blocked if it would book more than this line', async () => {
  const a = cafePage((p, b) => [200, { ok: true, stock_item: 'Milk', count_per_invoice_unit: b.count_per_invoice_unit, count_unit: 'L', cost_per_count_unit: 1,
    would_book: p.includes('/2/') ? [{ id: 2, invoice_date: '2026-12-01', description: 'Sundry Items', qty: 1, unit_price: 12 }]
      : [{ id: 4 }, { id: 2 }] }]);
  await a.run('cafeScreen()');
  await a.run("cafeCard('c1')");
  a.run("CAFE_ITEMS[50] = {stock_item_id: 50, name: 'Milk', count_unit: 'L'}; cafePickId(2, 50)");
  const line = a.el('cl2').innerHTML;
  assert.match(line, /This delivery only/);
  assert.doesNotMatch(line, /Words to match on future invoices/);
  a.el('cn2').value = '2';
  await a.run('cafePreview(2)');
  const prev = a.posts().find(c => /\/2\/preview$/.test(c.path)).body;
  assert.deepEqual(prev, { stock_item_id: 50, count_per_invoice_unit: 2, one_off: true });
  assert.match(a.el('cp2').innerHTML, /Book it/);
  await a.run('cafeBook(2)');
  const map = a.posts().find(c => /\/2\/map$/.test(c.path)).body;
  assert.equal(map.one_off, true); assert.equal('match_text' in map, false); assert.ok(map.op_id);
  // the other Sundry line: a preview that would book two lines is refused before any Book button
  await a.run("cafeCard('c2')");
  a.run("cafePickId(4, 50)");
  a.el('cn4').value = '1';
  await a.run('cafePreview(4)');
  assert.match(a.el('cp4').innerHTML, /would book more than this one line/);
  assert.doesNotMatch(a.el('cp4').innerHTML, /Book it/);
});

test('café normal line keeps words-to-match, the repeat note and Check-then-Book confirmation', async () => {
  const a = cafePage((p, b) => [200, { ok: true, stock_item: 'Milk', count_per_invoice_unit: b.count_per_invoice_unit, count_unit: 'L', cost_per_count_unit: 1, would_book: [{ id: 1 }, { id: 3 }] }]);
  await a.run('cafeScreen()');
  await a.run("cafeCard('c1')");
  a.run("CAFE_ITEMS[50] = {stock_item_id: 50, name: 'Milk', count_unit: 'L'}; cafePickId(1, 50)");
  assert.match(a.el('cl1').innerHTML, /Words to match on future invoices/);
  assert.match(a.el('cl1').innerHTML, /waiting on <b>2 lines<\/b>/);
  assert.match(a.el('cl1').innerHTML, /Units differ/);
  a.el('cn1').value = '12'; a.el('cm1').value = 'Milk Full Cream 2L';
  await a.run('cafeBook(1)');
  assert.equal(a.posts().filter(c => /\/map$/.test(c.path)).length, 0, 'no Book before Check');
  await a.run('cafePreview(1)');
  await a.run('cafeBook(1)');
  const map = a.posts().find(c => /\/1\/map$/.test(c.path)).body;
  assert.equal(map.match_text, 'Milk Full Cream 2L'); assert.equal('one_off' in map, false);
});

// ---------- Recent deliveries: Café tab, mixed invoices, month counts, set-up status, return keeps the place
const REC = { recent: [
  { kind: 'invoice', id: 'r1', supplier: 'Dairy Co', depts: ['Cafe'], date: '2026-12-03', lines: 3, booked: 3 },
  { kind: 'invoice', id: 'r2', supplier: 'Mixed Co', depts: ['Cafe', 'Grocer'], date: '2026-12-02', lines: 4, booked: 4,
    setups: [{ description: 'Oat milk 1L', setup_status: 'awaiting_price' }, { description: 'Kale', setup_status: 'pending' }] },
  { kind: 'invoice', id: 'r3', supplier: 'Veg Co', depts: ['Grocer'], date: '2026-12-01', lines: 2, booked: 2 } ],
  months: [{ month: '2026-11', count: 9, by_dept: { Cafe: 2, Grocer: 7 } }, { month: '2026-10', count: 5, by_dept: { Grocer: 5 } }, { month: '2026-09', count: 4 }] };
function recentPage({ owner = false, detail } = {}) {
  return page(async (p) => {
    if (p === '/recent-deliveries') return [200, structuredClone(REC)];
    if (p.startsWith('/recent-deliveries?month=')) return [200, { rows: [{ kind: 'invoice', id: 'm1', supplier: 'Old Café Co', depts: ['Cafe'], date: '2026-11-10', lines: 1, booked: 1 }] }];
    if (p.startsWith('/recent-deliveries/')) return detail ? detail(p) : [404, {}];
    return [200, { owner, items: [], cards: [], recent: [], months: [], staff: [] }];
  }, { owner });
}
test('Recent: Café tab (stored as Cafe) shows café and mixed invoices; labels say Café; copy covers retail and café', async () => {
  const a = recentPage();
  await a.run('goTab("deliveries")'); await flush();
  assert.match(a.app(), /Deliveries from the last 14 days — retail and café/);
  assert.match(a.app(), /id="rd-Cafe"[^>]*>Café</);
  a.run("RD.dept='Cafe'; drawRecent()");
  const h = a.el('recent').innerHTML;
  assert.match(h, /Dairy Co/); assert.match(h, /Mixed Co <span class="muted">· Café, Grocer/); assert.doesNotMatch(h, /Veg Co/);
  a.run("RD.dept='Grocer'; drawRecent()");
  assert.match(a.el('recent').innerHTML, /Mixed Co/); assert.doesNotMatch(a.el('recent').innerHTML, /Dairy Co/);
  a.run("RD.recent = []; RD.dept='Cafe'; drawRecent()");
  assert.match(a.el('recent').innerHTML, /No Café deliveries in the last 14 days/);
});
test('Recent: month headings use the selected tab count (by_dept), fall back to count, hide months with none', async () => {
  const a = recentPage();
  await a.run('goTab("deliveries")'); await flush();
  a.run("RD.dept='Cafe'; drawRecent()");
  const h = a.el('months').innerHTML;
  assert.match(h, /November 2026<\/b><span class="muted">2 deliveries/);
  assert.doesNotMatch(h, /October 2026/, 'no café in October');
  assert.match(h, /September 2026<\/b><span class="muted">4 deliveries/, 'older back end: overall count');
  a.run("RD.dept='All'; drawRecent()");
  assert.match(a.el('months').innerHTML, /November 2026<\/b><span class="muted">9 deliveries/);
});
test('Recent: new-product set-ups are shown under their invoice with a plain status', async () => {
  const a = recentPage();
  await a.run('goTab("deliveries")'); await flush();
  const h = a.el('recent').innerHTML;
  assert.match(h, /New product: Oat milk 1L — <b>in Square — waiting for a price, no label yet<\/b>/);
  assert.match(h, /New product: Kale — <b>being set up<\/b>/);
});
test('Recent: back from a delivery keeps the tab and reopens the months that were open', async () => {
  const a = recentPage({ detail: () => [200, { supplier: 'Old Café Co', invoice_number: '5', invoice_date: '2026-11-10', open_jobs: 0, owner: false,
    lines: [{ line_no: 1, description: 'Milk', qty: 6, unit: 'L', department: 'Cafe', status: 'booked', stock_name: 'Milk' }] }] });
  await a.run('goTab("deliveries")'); await flush();
  a.run("RD.dept='Cafe'; drawRecent()");
  await a.run("toggleMonth('2026-11')");
  assert.match(a.el('months').innerHTML, /Old Café Co/);
  await a.run("invoiceScreen('m1')");
  assert.match(a.app(), /<div class="muted">Café<\/div>/, 'line department shown as Café');
  assert.doesNotMatch(a.app(), /Cost ex GST|Match café lines/, 'staff: no costs, no café resolution');
  await a.run('homeScreen()'); await flush(); await flush();
  assert.equal(a.run('RD.dept'), 'Cafe');
  assert.match(a.el('months').innerHTML, /Old Café Co/, 'November reopened');
});
test('Recent detail: café resolution link only for the owner, and only when a café line is not booked', async () => {
  const det = (status) => () => [200, { supplier: 'Dairy Co', invoice_date: '2026-12-03', open_jobs: 0, owner: true, total_ex: 10,
    lines: [{ line_no: 1, description: 'Milk', qty: 6, unit: 'L', department: 'Cafe', status, line_total_ex_gst: 10 }] }];
  let a = recentPage({ owner: true, detail: det('waiting') });
  await a.run("invoiceScreen('r1')");
  assert.match(a.app(), /Match café lines \(only you see this\)/);
  a = recentPage({ owner: true, detail: det('booked') });
  await a.run("invoiceScreen('r1')");
  assert.doesNotMatch(a.app(), /Match café lines/);
});

// ---------- final review (PR #31): affirmative ok, real server outcome, neutral when unknown, max 1000, one-off id
test('only {ok: true} is a save: an empty 2xx is checked against the server like any unconfirmed reply', async () => {
  const a = countPage([BOX], () => [200, {}], { checked: radio(4, 'each', 36) });   // server did not save
  await openDelivery(a);
  a.el('n14').value = '36';
  await a.run('saveCount(14)');
  assert.doesNotMatch(a.app(), /Saved/);
  assert.match(a.app(), /Not saved yet/);
  assert.equal(a.run('COUNT_DRAFT[14].n'), '36');
});

test('lost reply, job closed by the system or answered by someone else: "already sorted" with the real details, never our booking', async () => {
  for (const [close, re] of [
    [t => { t.status = 'closed'; }, /Already sorted — Sorted already — nothing to do\./],
    [t => Object.assign(t, { status: 'done', done_by: 'Rach', answer: { name: 'Leeks', count: 30 } }), /Already sorted — Leeks: 30 per box, counted by Rach\./],
    [t => Object.assign(t, { status: 'done', done_by: 'Fern', answer: { name: 'Leeks', count: 24 } }), /Already sorted — Leeks: 24 per box, counted by Fern\./],
    [t => Object.assign(t, { status: 'escalated', done_by: 'Rach', answer: { count: 2, note: 'unit: each' } }), /Already sorted — Sent as a new product by Rach/]]) {
    const a = countPage([BOX], (id, b, st) => { close(st.tasks.find(x => x.id === id)); return 'offline'; }, { checked: radio(4, 'each', 36) });
    await openDelivery(a);
    a.el('n14').value = '36';
    await a.run('saveCount(14)');
    assert.match(a.app(), re);
    assert.doesNotMatch(a.app(), /Saved|Stock booked/, 'not claimed as our booking');
  }
});

test('lost reply and the job is missing or the re-read is malformed: neutral "couldn\'t confirm", answers kept, data not wiped', async () => {
  for (const reread of ['missing', 'malformed']) {
    let n = 0;
    const st = { tasks: structuredClone([BOX]) };
    const a = page(async (p, b) => {
      if (p === '/deliveries') return ++n === 1 ? [200, { owner: false, staff: ['Fern'], cards: [card(st.tasks)] }]
        : reread === 'missing' ? [200, { owner: false, staff: ['Fern'], cards: [card([])] }] : [200, { error: 'partial' }];
      if (/\/count$/.test(p)) return 'offline';
      return [200, { owner: false, items: [], cards: [], recent: [], months: [], staff: [] }];
    }, { checked: radio(4, 'each', 36) });
    await openDelivery(a);
    a.el('n14').value = '36';
    await a.run('saveCount(14)');
    assert.match(a.app(), /confirm whether this was saved\. Your answers are still here: tap Refresh to check/, reread);
    assert.doesNotMatch(a.app(), /Saved|Not saved yet/, reread);
    assert.equal(a.run('COUNT_DRAFT[14].n'), '36');
    if (reread === 'malformed') assert.equal(a.run('DLV.cards.length'), 1, 'malformed read did not replace the shown data');
  }
});

test('a confirmed save shows the server outcome; the count limit is 1000 (the count RPC maximum)', async () => {
  const a = countPage([BOX], (id, b, st) => { Object.assign(st.tasks[0], { status: 'done', done_by: b.by, answer: { name: 'Leeks', count: b.count } }); return [200, { ok: true }]; }, { checked: radio(4, 'each', 36) });
  await openDelivery(a);
  a.el('n14').value = '1001';
  a.run('saveCount(14)');
  assert.match(a.el('cm14').innerHTML, /1001 is more than the app can save — 1000 is the most per box/);
  assert.equal(a.posts().length, 0);
  a.el('n14').value = '36';
  await a.run('saveCount(14)');
  assert.match(a.app(), /Saved\. Leeks: 36 per box, counted by Fern\. Stock booked and price checked\./);
  assert.match(a.app(), /Leeks: 36 per box\. Counted by Fern/);
});

test('café one-off preview must name this exact line id; a missing or other id is refused', async () => {
  for (const wb of [[{ id: null }], [{}], [{ id: 99 }]]) {
    const a = cafePage((p, b) => [200, { ok: true, stock_item: 'Milk', count_per_invoice_unit: 1, count_unit: 'L', cost_per_count_unit: 1, would_book: wb }]);
    await a.run('cafeScreen()');
    await a.run("cafeCard('c1')");
    a.run("CAFE_ITEMS[50] = {stock_item_id: 50, name: 'Milk', count_unit: 'L'}; cafePickId(2, 50)");
    a.el('cn2').value = '1';
    await a.run('cafePreview(2)');
    assert.match(a.el('cp2').innerHTML, /would book more than this one line/, JSON.stringify(wb));
    assert.doesNotMatch(a.el('cp2').innerHTML, /Book it/);
  }
});

test('owner screen: automatic set-ups are not in the action list; manual ones are labelled; older unknown ones are neutral', async () => {
  const esc = (id, setup) => ({ ...BOX, id, status: 'escalated', done_by: 'Fern', answer: { count: 3, note: 'unit: each', ...(setup ? { setup } : {}) },
    info: { ...BOX.info, description: 'Item ' + (setup || 'unknown') } });
  const a = countPage([esc(21, 'automatic'), esc(22, 'manual'), esc(23, null)], () => [200, {}], { owner: true });
  await a.run('fetchDeliveries()');
  await a.run('joshScreen()');
  const h = a.app();
  assert.doesNotMatch(h, /Item automatic/, 'automatic set-up is not an owner action');
  assert.match(h, /New products to set up \(manual\)[\s\S]*Item manual/);
  assert.match(h, /New products counted earlier<\/h3><p class="muted">Counted before set-up status was recorded\. Check whether each one is already in Square before doing anything\.[\s\S]*Item unknown/);
  assert.doesNotMatch(h.split('New products counted earlier')[1], /chat with Claude/, 'no instruction to create the older ones');
});

// 10 Dec 2026: staff are told the real set-up state; Josh sees what to check and a count.
test('automatic set-up guidance follows the receipt state', () => {
  const h = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
  assert.match(h, /needs_josh: "Waiting on Josh: the automatic set-up wasn't sure/);
  assert.match(h, /setupGuidance\(setupOf\(a\), setupStateOf\(a\)\)/);
  assert.match(h, /— new product, \$\{esc\(setupDone\(t\)\)\}/);
  assert.match(h, /What to check: <b>/);
  assert.match(h, /Typing a price approves this set-up as shown/);
  assert.match(h, /function joshCounts\(v\) \{[^}]*setupCount\(v\)/);
});
