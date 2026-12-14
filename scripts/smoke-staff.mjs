#!/usr/bin/env node
// Synthetic browser smoke for staff counts, Running low, owner café one-offs and the Recent "Café" tab (4 Dec 2026),
// plus the bottom tab bar (5 Dec 2026): Today, Deliveries, Find, Stock, and Josh for the owner only.
// Real Chromium at iPad size (820x1180, touch) with index.html from this repo. Every request is answered in-page:
// delivery-app, owner-cafe-lines and owner-tag-price are mocked with synthetic data; any other Supabase host is refused
// and fails the run; other hosts (fonts) get an empty reply. No network, no keys, no production data.
//   node scripts/smoke-staff.mjs [screenshot-dir]
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const page_ = fileURLToPath(new URL('../index.html', import.meta.url));
const shots = process.argv[2];

const task = (id, description, qty, unit, unit_price, candidates) => ({ id, kind: 'count', status: 'open', info: { description, qty, unit, unit_price }, candidates });
const st = {
  tasks: [
    task(101, 'Beans Green Round', 0.5, 'Kg', 9.5, [{ stock_item_id: 1, name: 'Beans green', count_unit: 'kg', last_count: 1 }]),
    task(102, 'Kale Tuscan', 5, 'Bunch', 2.8, [{ stock_item_id: 2, name: 'Kale Tuscan', count_unit: 'bunch', last_count: 1 }]),
    task(103, 'Leeks DEC', 1, 'DEC', 60, [{ stock_item_id: 4, name: 'Leeks', count_unit: 'each', last_count: 36 }]),
    task(104, 'Sundry Fruit Sundry', 5, 'bunch', 4, []),
    task(105, 'Spinach Baby', 1, 'Box', 22, [{ stock_item_id: 5, name: 'Spinach baby', count_unit: 'each', last_count: 12 }]),
  ],
  countMode: {}, posts: [], requests: [], cafe: [], offPage: { production: [], other: [] },
};
const card = () => ({ source_id: 'SYN-1', supplier: 'Synthetic Produce', invoice_date: '2026-12-04', invoice_number: 'T1', tasks: st.tasks, boxes: [] });
const CAFE = { cards: [
  { source_id: 'c1', supplier: 'Dairy Co', invoice_number: '901', invoice_date: '2026-12-01', open: 2, lines: [
    { id: 1, description: 'Milk Full Cream 2L', qty: 6, unit: 'Each', unit_price: 3.1, status: 'open' },
    { id: 2, description: 'Sundry Items', qty: 1, unit: 'Each', unit_price: 12, status: 'open' }] },
  { source_id: 'c2', supplier: 'Dairy Co', invoice_number: '915', invoice_date: '2026-12-03', open: 1, lines: [
    { id: 3, description: 'Milk Full Cream 2L', qty: 6, unit: 'Each', unit_price: 3.2, status: 'open' }] }] };

function deliveryApp(method, path, body, owner = false) {
  const m = path.match(/^\/tasks\/(\d+)\/count$/);
  if (m && method === 'POST') {
    const id = Number(m[1]), t = st.tasks.find(x => x.id === id), mode = st.countMode[id];
    st.posts.push({ id, ...body }); delete st.countMode[id];
    if (mode === 'refuse') return [400, { ok: false, error: 'Synthetic refusal: try again.' }];
    if (mode === 'system-closed') { t.status = 'closed'; return [503, { error: 'Synthetic: no reply.' }]; }
    if (mode !== 'unsaved') Object.assign(t, { status: body.stock_item_id ? 'done' : 'escalated', done_by: body.by,
      answer: { name: t.candidates.find(c => c.stock_item_id === body.stock_item_id)?.name, count: body.count, note: body.note, ...(body.stock_item_id ? {} : { setup: 'automatic' }) } });
    if (mode === 'lost' || mode === 'unsaved') return [503, { error: 'Synthetic: no reply.' }];
    return [200, { ok: true, ...(body.stock_item_id ? {} : { setup: 'automatic' }) }];
  }
  if (path.startsWith('/today')) return [200, {ok:true,parts:{}}];
  if (path === '/notes') return [200,{owner,staff:['Fern','Rach'],open:[],done_today:[]}];
  if (path.startsWith('/calendar?')) return [200,{owner,notes:[],use_by:[],deliveries:{},suppliers:[]}];
  if (path === '/claims') return [200,{owner,claims:[]}];
  if (path === '/garden/unmatched') return [200,{reports:[]}];
  if (path.startsWith('/owner/due-today')) return [200,{suppliers:[]}];
  if (path === '/deliveries') return [200, { owner, staff: ['Fern', 'Rach'], cards: [card()] }];
  if (path === '/prices/all') return [200, { ok: true, checked_at: '2026-12-05T00:00:00Z', rows: [{ d: 'Grocer', s: 'Fruit', i: 'Apples Pink Lady', p: 6.9, u: 'kg' }] }];
  if (path === '/order-requests' && method === 'GET') return [200, { owner: false, staff: ['Fern', 'Rach'], requests: [] }];
  if (path === '/order-requests' && method === 'POST') { st.requests.push(body); return st.requests.length === 1 ? [503, { ok: false, code: 'uncertain', error: 'x' }]
    : [200, { ok: true, request: { id: 7, name: body.free_text, requested_by: body.by, status: 'open' } }]; }
  if (path === '/recent-deliveries') return [200, { recent: [
    { kind: 'invoice', id: 'r1', supplier: 'Dairy Co', depts: ['Cafe'], date: '2026-12-03', lines: 3, booked: 3 },
    { kind: 'invoice', id: 'SYN-1', supplier: 'Synthetic Produce', depts: ['Grocer'], date: '2026-12-04', lines: 4, booked: 3, setups: [{ description: 'Sundry Fruit Sundry', setup_status: 'pending' }] }],
    months: [{ month: '2026-11', count: 9, by_dept: { Cafe: 2, Grocer: 7 } }] }];
  if (path.startsWith('/recent-deliveries/')) return [200, { supplier: 'Dairy Co', invoice_number: '1', invoice_date: '2026-12-03', open_jobs: 0, owner: false,
    lines: [{ line_no: 1, description: 'Milk', qty: 6, unit: 'L', department: 'Cafe', status: 'booked', stock_name: 'Milk' }] }];
  if (path.startsWith('/order-items/search')) return [200, []];
  if (path === '/garden/catalogue') return [200, { ok: true, owner, staff: ['Fern', 'Rach'], products: [] }];   // Find > Garden (v30); empty synthetic list
  if (method === 'GET' && path === '/owner/grocer-inbox') return [200, { items: [] }];
  if (method === 'GET' && path === '/owner/aged-jobs') return [200, { days: 4, total: 0, jobs: [] }];
  if (method === 'GET' && path === '/shift') return [200, { labels_ready: [], counts_done: [], low_arrived_today: [], tags_done_today: 0 }];
  if (method === 'GET' && path === '/enquiries') return [200, { open: [], finished: [], staff: ['Fern','Rach'] }];
  if (method === 'GET' && ['/owner/needs','/owner/awaiting','/owner/awaiting-retail'].includes(path)) return [200, []];
  if (path === '/recent') return [200, { owner, items: [] }];
  return [200, { owner: false, staff: ['Fern', 'Rach'], cards: [], recent: [], months: [] }];
}
function cafeApi(method, path, body) {
  if (path === '/owner/cafe-lines') return [200, structuredClone(CAFE)];
  if (path.startsWith('/owner/cafe-lines/suggest')) return [200, { 2: [{ stock_item_id: 50, name: 'Fruit (café)', count_unit: 'kg' }] }];
  if (/\/preview$/.test(path)) { st.cafe.push(['preview', body]); return [200, { ok: true, stock_item: 'Fruit (café)', count_per_invoice_unit: body.count_per_invoice_unit, count_unit: 'kg', cost_per_count_unit: 6, would_book: [{ id: 2, invoice_date: '2026-12-01', description: 'Sundry Items', qty: 1, unit_price: 12 }] }]; }
  if (/\/map$/.test(path)) { st.cafe.push(['map', body]); return [200, { ok: true, stock_item: 'Fruit (café)', count_per_invoice_unit: body.count_per_invoice_unit, count_unit: 'kg', lines_booked: 1 }]; }
  return [200, { cards: [] }];
}

const results = [], errors = [];
const step = async (name, fn) => { try { await fn(); results.push(['pass', name]); } catch (e) { results.push(['FAIL', name + ': ' + String(e.message).split('\n')[0]]); } };
const expect = (c, m) => { if (!c) throw new Error(m); };
const browser = await chromium.launch();
async function open(owner) {
  const ctx = await browser.newContext({ viewport: { width: 820, height: 1180 }, hasTouch: true, isMobile: true, deviceScaleFactor: 1 });
  await ctx.route('**/*', async (route) => {
    const req = route.request(), url = new URL(req.url());
    if (url.protocol === 'file:' || url.protocol === 'data:') return route.continue();
    const body = req.postData() ? JSON.parse(req.postData()) : null;
    const answer = (r) => route.fulfill({ status: r[0], contentType: 'application/json', body: JSON.stringify(r[1]) });
    if (url.pathname.includes('/functions/v1/delivery-app')) return answer(deliveryApp(req.method(), url.pathname.replace(/^.*\/delivery-app/, '') + url.search, body, !!req.headers()['x-owner-key']));
    if (url.pathname.includes('/functions/v1/owner-cafe-lines')) return answer(cafeApi(req.method(), url.pathname.replace(/^.*\/owner-cafe-lines/, '') + url.search, body));
    if (url.pathname.includes('/functions/v1/owner-tag-price')) return answer([200, { ok: true }]);
    if (/supabase\.(co|in)$/.test(url.hostname)) { st.offPage.production.push(req.method() + ' ' + url.host + url.pathname); return route.abort(); }
    st.offPage.other.push(url.host);
    return route.fulfill({ status: 200, contentType: req.resourceType() === 'stylesheet' ? 'text/css' : 'text/plain', body: '' });
  });
  const p = await ctx.newPage();
  p.on('pageerror', e => errors.push(String(e)));
  // synthetic 4xx/5xx answers are expected in this run; only other console errors count
  p.on('console', m => { if (m.type() === 'error' && !/status of (400|503)/.test(m.text())) errors.push(m.text()); });
  await p.goto('file://' + page_ + '#key=' + 'd'.repeat(48) + (owner ? '&owner=' + 'e'.repeat(48) : ''));
  return p;
}

const p = await open(false);
const row = (id) => p.locator('#cr' + id), q = (id) => p.locator('#qq' + id).innerText();
await step('open the delivery', async () => { await p.getByRole('button', { name: /Synthetic Produce/ }).first().tap(); await p.getByText('Count these boxes').waitFor(); });
await step('per kg: "leave this at 1", 1 pre-filled; typing the invoice 0.5 asks to confirm; 1 saves straight away', async () => {
  await row(101).getByLabel(/Beans green/).check();
  expect(/Nothing to weigh: leave this at 1/.test(await q(101)) && await p.inputValue('#n101') === '1', 'question/fill');
  await p.fill('#n101', '0.5');
  await row(101).getByRole('button', { name: 'Save count' }).tap();
  await row(101).getByText(/charged per kg.*usually 1, not the 0.5/).waitFor();
  expect(st.posts.length === 0, 'sent before confirming');
  await p.fill('#n101', '1');
  await row(101).getByRole('button', { name: 'Save count' }).tap();
  await p.getByRole('button', { name: 'Fern' }).tap();
  await p.getByText(/Saved\. Beans green: 1 per kg, counted by Fern\. Stock booked/).waitFor();
  expect(st.posts.at(-1).count === 1, JSON.stringify(st.posts.at(-1)));
});
await step('per bunch: "5 bunches came … each bunch? Usually 1", saves 1 per bunch', async () => {
  await row(102).getByLabel(/Kale/).check();
  expect(/5 bunches/.test(await q(102)) && await p.inputValue('#n102') === '1', 'question/fill');
  await row(102).getByRole('button', { name: 'Save count' }).tap();
  await p.getByText(/Kale Tuscan: 1 per bunch/).first().waitFor();
});
await step('refused save keeps the product and count on screen', async () => {
  st.countMode[103] = 'refuse';
  await row(103).getByLabel(/Leeks/).check();
  await p.fill('#n103', '36');
  await row(103).getByRole('button', { name: 'Save count' }).tap();
  await p.getByText(/Synthetic refusal/).waitFor();
  expect(await row(103).getByLabel(/Leeks/).isChecked() && await p.inputValue('#n103') === '36', 'answers lost');
});
await step('uncertain reply, not saved: answers kept, "Not saved yet", one send', async () => {
  st.countMode[103] = 'unsaved'; const n0 = st.posts.length;
  await row(103).getByRole('button', { name: 'Save count' }).tap();
  await p.getByText(/Not saved yet — the connection dropped/).waitFor();
  expect(st.posts.length - n0 === 1 && await p.inputValue('#n103') === '36', 'resent or lost');
  expect((await p.locator('#busy').innerText()).trim() === '', 'top banner shown as well');
});
await step('uncertain reply, actually saved: re-read shows the saved result', async () => {
  st.countMode[103] = 'lost';
  await row(103).getByRole('button', { name: 'Save count' }).tap();
  await p.getByText(/Saved \(checked after a connection problem\)/).waitFor();
  await p.getByText(/Leeks: 36 per box/).first().waitFor();
});
await step('lost reply but the system closed the job: "Already sorted", never claimed as our booking', async () => {
  st.countMode[105] = 'system-closed';
  await row(105).getByLabel(/Spinach/).check();
  await p.fill('#n105', '12');
  await row(105).getByRole('button', { name: 'Save count' }).tap();
  await p.getByText(/Already sorted — Sorted already — nothing to do\. Your answer wasn't needed\./).waitFor();
  expect(!/Stock booked/.test(await p.locator('#app').innerText()), 'claimed our booking');
});
await step('a count above 1000 is refused before sending (count RPC maximum)', async () => {
  const n0 = st.posts.length;
  await row(104).getByLabel(/None of these/).check();
  await p.selectOption('#us104', 'bunch');
  await p.fill('#n104', '1001');
  await row(104).getByRole('button', { name: 'Save count' }).tap();
  await row(104).getByText(/1000 is the most per bunch/).waitFor();
  expect(st.posts.length === n0, 'sent');
});
await step('one-off "None of these": confirm first, then automatic set-up guidance pointing to Recent deliveries', async () => {
  await row(104).getByLabel(/None of these/).check();
  await p.selectOption('#us104', 'bunch');
  await p.fill('#n104', '1');
  await row(104).getByRole('button', { name: 'Save count' }).tap();
  await row(104).getByText(/one-off line/).waitFor();
  await row(104).getByRole('button', { name: 'Save count' }).tap();
  await p.getByText(/being set up automatically\. Follow it under this delivery in Recent deliveries/).first().waitFor();
  if (shots) await p.screenshot({ path: shots + '/smoke-staff-counts.png', fullPage: true });
});
await step('Recent: set-up status under the invoice; Café tab filters; detail and back keeps the tab', async () => {
  await p.getByRole('button', { name: 'Done for now' }).tap();
  await p.getByRole('heading', { name: 'Notes for next shift' }).waitFor();   // back to Today, where the delivery was opened
  await p.getByRole('button', { name: 'Deliveries', exact: true }).tap();
  await p.getByText(/New product: Sundry Fruit Sundry — being set up/).waitFor();
  await p.locator('#rd-Cafe').tap();
  const rec = await p.locator('#recent').innerText();
  expect(/Dairy Co/.test(rec) && !/Synthetic Produce/.test(rec), rec);
  expect(/2 deliveries/.test(await p.locator('#months').innerText()), 'month count for Café');
  await p.getByText('Dairy Co').first().tap();
  await p.getByText(/Back to deliveries/).waitFor();
  expect(!/Cost ex GST/.test(await p.locator('#app').innerText()), 'staff saw costs');
  await p.getByRole('button', { name: 'Back to deliveries' }).tap();
  await p.locator('#rd-Cafe.primary').waitFor();
});
await step('tab bar: Today, Deliveries, Find (Produce / Garden), Stock; no Josh tab on the staff iPad; targets at least 44px', async () => {
  const tabs = ['Today', 'Deliveries', 'Find', 'Stock'];
  for (const t of tabs) { const b = await p.getByRole('button', { name: t, exact: true }).boundingBox(); expect(b && b.height >= 44 && b.width >= 44, t + ' ' + JSON.stringify(b)); }
  expect(!(await p.locator('#tab-josh').isVisible()), 'Josh tab shown to staff');
  await p.getByRole('button', { name: 'Find', exact: true }).tap();
  await p.getByRole('heading', { name: 'Shelf prices' }).waitFor();
  expect(!(await p.locator('#find-chips').innerText()).includes('Gift Store'), 'Gift Store chip shown');
  await p.locator('#fc-garden').tap();
  await p.locator('#gg-Pots').waitFor();   // Garden lookup (v30) replaced the "Coming soon." placeholder
  await p.locator('#gg-Ornaments').waitFor();
  await p.getByRole('button', { name: 'Stock', exact: true }).tap();
  await p.getByRole('heading', { name: 'Running low' }).waitFor();
  await p.getByRole('button', { name: 'Find', exact: true }).tap();
  await p.locator('#gg-Pots').waitFor();   // remembers the last chip
  await p.locator('#fc-produce').tap();
  await p.getByRole('button', { name: 'Today', exact: true }).tap();
  await p.getByRole('heading', { name: 'Notes for next shift' }).waitFor();
});
await step('Running low: uncertain save shows one inline message naming the name; same name saves', async () => {
  await p.getByRole('button', { name: 'Stock', exact: true }).tap();
  await p.fill('#lowq', 'Paper bags');
  await p.getByRole('button', { name: /Not listed/ }).tap();
  await p.getByRole('button', { name: 'Rach' }).tap();
  await p.locator('#low-msg', { hasText: /Tap Rach again — it won't be added twice/ }).waitFor();
  expect((await p.locator('#busy').innerText()).trim() === '', 'top banner too');
  await p.getByRole('button', { name: 'Rach' }).tap();
  await p.getByText('Added to the list').waitFor();
  expect(st.requests[0].op_id === st.requests[1].op_id, 'different op');
});

const o = await open(true);
await step('owner: Josh tab shown; café: repeated line first; one-off books this line only with no match words', async () => {
  await o.getByRole('button', { name: 'Josh', exact: true }).tap();
  await o.getByRole('button', { name: /café lines/ }).tap();
  await o.getByText(/Waiting on more than one invoice/).waitFor();
  expect(/Milk Full Cream 2L · Dairy Co\s*2 lines on 2 invoices/.test(await o.locator('#app').innerText()), 'group');
  await o.getByRole('button', { name: /Dairy Co · 901/ }).tap();
  await o.getByRole('button', { name: 'Fruit (café)' }).tap();
  const line = o.locator('#cl2');
  await line.getByText(/This delivery only/).waitFor();
  expect(!(await line.innerText()).includes('Words to match'), 'match words shown');
  await o.fill('#cn2', '1.5');
  await line.getByRole('button', { name: 'Check' }).tap();
  await line.getByRole('button', { name: 'Book it' }).tap();
  await line.getByText(/Booked to/).waitFor();
  const [pv, mp] = [st.cafe.find(x => x[0] === 'preview')[1], st.cafe.find(x => x[0] === 'map')[1]];
  expect(pv.one_off === true && !('match_text' in pv) && mp.one_off === true && !('match_text' in mp) && mp.op_id, JSON.stringify([pv, mp]));
  if (shots) await o.screenshot({ path: shots + '/smoke-staff-cafe.png', fullPage: true });
});
await step('no page or console errors', async () => expect(!errors.length, errors.join(' | ')));
await step('no request reached a production service (all answered locally)', async () => expect(!st.offPage.production.length, st.offPage.production.join(' | ')));
await browser.close();

for (const [s, n] of results) console.log(`${s}: ${n}`);
const failed = results.filter(r => r[0] !== 'pass').length;
console.log(`${results.length - failed} passed, ${failed} failed`);
console.log('stubbed non-app hosts:', [...new Set(st.offPage.other)].join(', ') || 'none');
process.exit(failed ? 1 : 0);
