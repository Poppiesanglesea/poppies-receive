#!/usr/bin/env node
// Synthetic browser smoke for the staff pilots (5 Dec 2026): This shift, short/damaged claims, Dench bread helper.
// Real Chromium at iPad size (820x1180, touch) with index.html from this repo and the clock fixed inside the pilot
// (Sun 6 Dec 2026, Melbourne). Every request is answered in-page with synthetic data; any other Supabase host is
// refused and fails the run; other hosts (fonts) get an empty reply. No network, no keys, no production data.
//   node scripts/smoke-pilots.mjs [screenshot-dir]
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const page_ = fileURLToPath(new URL('../index.html', import.meta.url));
const shots = process.argv[2];

const st = { claims: [], posts: [], claimMode: [], offPage: { production: [], other: [] } };
const SHIFT = { today: '2026-12-06', now: '2026-12-05T23:30:00Z',
  counts_open: [{ task_id: 1, source_id: 'SYN-1', supplier: 'Synthetic Produce', invoice_date: '2026-12-05', description: 'Kale Tuscan' }],
  counts_done: [{ task_id: 2, supplier: 'Synthetic Produce', description: 'Leeks', count: 36, status: 'done', by: 'Fern', at: '2026-12-05T22:10:00Z' }],
  tags_open: [{ task_id: 3, source_id: 'SYN-1', supplier: 'Synthetic Produce', name: 'Apples Pink Lady' }], tags_done_today: 1,
  labels_ready: [{ receipt_id: 'r-1', kind: 'photo', supplier: 'Gift Test', department: 'Gift Store', at: '2026-12-05T21:00:00Z' }],
  low_on_order: [{ id: 7, name: 'Oat milk', supplier: 'Dairy Test', requested_by: 'Rach', status: 'on_order' }],
  low_open: [{ id: 8, name: 'Paper bags', requested_by: 'Fern', status: 'open' }], low_arrived_today: [], claims_open: [] };
const INV = { source_id: 'SYN-1', supplier: 'Synthetic Produce', invoice_number: 'T1', invoice_date: '2026-12-05', open_jobs: 0,
  lines: [{ line_no: 1, description: 'Apples Pink Lady 12kg', qty: 4, unit: 'box', department: 'Grocer', status: 'booked', stock_name: 'Apples' },
          { line_no: 2, description: 'Pears Packham 10kg', qty: 2, unit: 'box', department: 'Grocer', status: 'booked', stock_name: 'Pears' }] };
const day = (d, q) => ({ date: d, qty: q });
const BREAD = { supplier: 'Dench', weekday: 5, today: '2026-12-06', delivery_date: '2026-12-11', weeks: 8, future_ignored: 0, verified: 0, proxy: 4,
  weekdays: { 5: 4, 1: 3, 6: 2 }, schedule: { delivery_days: ['Fri'], standing_order: true, standing_order_note: 'Synthetic standing order' },
  deliveries: ['2026-11-13', '2026-11-20', '2026-11-27', '2026-12-04'].map(d => ({ date: d, invoice_date: d, basis: 'invoice_date' })),
  products: [
    { key: 'sourdough 800', name: 'Sourdough 800', variants: ['Sourdough 800'], present: 4, deliveries: 4, median: 5, min: 4, max: 6, suggested: 5,
      by_day: [day('2026-11-13', 4), day('2026-11-20', 5), day('2026-11-27', 6), day('2026-12-04', 5)], flags: [] },
    { key: 'rye 500', name: 'Rye 500', variants: ['Rye 500'], present: 1, deliveries: 4, median: 0, min: 0, max: 2, suggested: 0,
      by_day: [day('2026-11-13', 0), day('2026-11-20', 2), day('2026-11-27', 0), day('2026-12-04', 0)], flags: ['occasional'] }],
  excluded: [{ description: 'Delivery', reason: 'delivery or fee', lines: 4 }], holidays: [] };

function deliveryApp(method, path, body, owner) {
  if (path === '/shift') return [200, { ...SHIFT, owner }];
  if (path === '/claims' && method === 'GET') return [200, { owner, staff: ['Fern', 'Rach'], pilot: { from: '2026-12-05', to: '2026-12-18', open: true },
    claims: st.claims.map(c => owner ? { ...c, affected_value_ex_gst: 12.5 } : c) }];
  if (path === '/claims' && method === 'POST') {
    st.posts.push(body);
    if (st.claimMode.shift() === 'lost') return [503, { ok: false, code: 'uncertain', error: 'x' }];
    const l = INV.lines.find(x => x.line_no === body.line_no);
    const c = { id: 1, source_id: body.source_id, line_no: body.line_no, supplier: INV.supplier, invoice_number: 'T1', invoice_date: INV.invoice_date,
      description: l.description, unit: l.unit, invoiced_qty: l.qty, kind: body.kind, qty_received: body.qty_received, qty_affected: body.qty_affected,
      reported_by: body.by, status: 'reported', events: body.note ? [{ action: 'report', note: body.note, by: body.by, at: '2026-12-05T23:40:00Z' }] : [],
      ...(owner ? { affected_value_ex_gst: 12.5 } : {}) };
    if (!st.claims.length) st.claims.push(c);
    return [200, { ok: true, claim: c }];
  }
  const cm = path.match(/^\/claims\/(\d+)$/);
  if (cm && method === 'POST') {
    st.posts.push(body);
    const c = st.claims.find(x => x.id === Number(cm[1]));
    if (body.action === 'note') c.events.push({ action: 'note', note: body.note, by: body.by, at: '2026-12-05T23:50:00Z' });
    else { c.status = body.action; if (body.action === 'closed') c.closed_evidence = body.note; }
    return [200, { ok: true, claim: { ...c, ...(owner ? { affected_value_ex_gst: 12.5 } : {}) } }];
  }
  if (path.startsWith('/owner/bread-helper')) return owner ? [200, BREAD] : [403, { error: 'owner only' }];
  if (path === '/recent-deliveries') return [200, { recent: [{ kind: 'invoice', id: 'SYN-1', supplier: 'Synthetic Produce', depts: ['Grocer'], date: '2026-12-05', lines: 2, booked: 2 }], months: [] }];
  if (path.startsWith('/recent-deliveries/')) return [200, { ...INV, owner }];
  if (path === '/deliveries') return [200, { owner, staff: ['Fern', 'Rach'], cards: [{ source_id: 'SYN-1', supplier: 'Synthetic Produce', invoice_date: '2026-12-05', tasks: [], boxes: [] }] }];
  if (path === '/recent') return [200, { owner, items: [] }];
  return [200, { owner, staff: ['Fern', 'Rach'], cards: [], recent: [], months: [], items: [] }];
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
    if (url.pathname.includes('/functions/v1/owner-cafe-lines')) return answer([200, { cards: [] }]);
    if (url.pathname.includes('/functions/v1/owner-tag-price')) return answer([200, { ok: true }]);
    if (/supabase\.(co|in)$/.test(url.hostname)) { st.offPage.production.push(req.method() + ' ' + url.host + url.pathname); return route.abort(); }
    st.offPage.other.push(url.host);
    return route.fulfill({ status: 200, contentType: req.resourceType() === 'stylesheet' ? 'text/css' : 'text/plain', body: '' });
  });
  const p = await ctx.newPage();
  await p.clock.setFixedTime(new Date('2026-12-05T23:30:00Z'));   // Sun 6 Dec 10:30 Melbourne
  p.on('pageerror', e => errors.push(String(e)));
  p.on('console', m => { if (m.type() === 'error' && !/status of (503)/.test(m.text())) errors.push(m.text()); });
  await p.goto('file://' + page_ + '#key=' + 'd'.repeat(48) + (owner ? '&owner=' + 'e'.repeat(48) : ''));
  return p;
}

const p = await open(false);
await step('home shows the This shift tile beside Running low and Shelf prices', async () => {
  await p.getByRole('button', { name: /This shift/ }).waitFor();
  const boxes = await Promise.all(['Running low', 'Shelf prices', 'This shift'].map(n => p.getByRole('button', { name: new RegExp(n) }).first().boundingBox()));
  expect(boxes.every(b => b && b.width > 150 && b.y === boxes[0].y), 'tiles not in one row: ' + JSON.stringify(boxes));
});
await step('This shift: to do, on order and done today, with no fields to type in', async () => {
  await p.getByRole('button', { name: /This shift/ }).tap();
  await p.getByText('Counts to do').waitFor();
  const t = await p.locator('#app').innerText();
  for (const s of ['Kale Tuscan', 'Change tag: Apples Pink Lady', 'In Square — print the label', 'Paper bags', 'Oat milk', 'Leeks: 36 counted by Fern', '1 shelf tag changed'])
    expect(t.includes(s), 'missing ' + s);
  expect(await p.locator('#app input, #app textarea').count() === 0, 'typing fields on the handover');
  if (shots) await p.screenshot({ path: shots + '/smoke-pilots-shift.png', fullPage: true });
});
await step('Open on a count goes to that delivery', async () => {
  await p.getByRole('button', { name: 'Open' }).first().tap();
  await p.getByText(/Synthetic Produce/).first().waitFor();
});
await step('claim: Short/damaged on an invoice line; lost reply keeps answers; retry sends the same op_id', async () => {
  await p.getByRole('button', { name: 'Home' }).tap();
  await p.locator('#recent').getByText(/Synthetic Produce/).first().tap();
  await p.getByRole('button', { name: 'Short/damaged' }).first().tap();
  await p.getByText(/Apples Pink Lady 12kg — invoiced/).waitFor();
  await p.getByRole('button', { name: /Short — fewer arrived/ }).tap();
  await p.fill('#cf-rec', '3');
  expect(await p.inputValue('#cf-aff') === '1', 'missing not filled: ' + await p.inputValue('#cf-aff'));
  await p.fill('#cf-note', 'one box not on the truck');
  await p.getByRole('button', { name: 'Fern' }).tap();
  st.claimMode = ['lost'];
  await p.getByRole('button', { name: 'Save claim' }).tap();
  await p.getByText(/couldn't confirm whether this was saved/).waitFor();
  expect(await p.inputValue('#cf-rec') === '3' && await p.inputValue('#cf-note') === 'one box not on the truck', 'answers lost');
  await p.getByRole('button', { name: 'Save claim' }).tap();
  await p.getByText(/Saved\. Short 1 × Apples Pink Lady 12kg is reported for Josh/).waitFor();
  expect(st.posts.length === 2 && st.posts[0].op_id === st.posts[1].op_id, 'op_id changed: ' + JSON.stringify(st.posts));
  expect(!/ex GST/.test(await p.locator('#app').innerText()), 'staff sees a cost');
  if (shots) await p.screenshot({ path: shots + '/smoke-pilots-claims-staff.png', fullPage: true });
});
await step('claim: staff note asks for a name; no status buttons for staff', async () => {
  expect(await p.getByRole('button', { name: /Close|Credit received|Replacement due/ }).count() === 0, 'status buttons for staff');
  await p.fill('#cn-1', 'photo on the iPad');
  await p.getByRole('button', { name: 'Add note' }).tap();
  await p.getByRole('button', { name: 'Rach' }).tap();
  await p.getByText(/Note added/).waitFor();
  expect(st.posts.at(-1).by === 'Rach' && st.posts.at(-1).action === 'note', JSON.stringify(st.posts.at(-1)));
});

const o = await open(true);
await step('owner: claim value shown to Josh only; close needs evidence then closes', async () => {
  await o.getByRole('button', { name: /supplier claims/ }).tap();
  await o.getByText(/\$12\.50 ex GST/).waitFor();
  await o.getByRole('button', { name: /Close/ }).tap();
  await o.getByText(/Type the evidence first/).waitFor();
  await o.getByRole('button', { name: 'Credit received' }).tap();
  await o.getByText(/Claim marked credit received/).waitFor();
  await o.fill('#cn-1', 'Credit note SYN-CN1');
  await o.getByRole('button', { name: /Close/ }).tap();
  await o.getByText(/Claim marked closed/).waitFor();
  expect(st.posts.at(-1).action === 'closed' && st.posts.at(-1).note === 'Credit note SYN-CN1' && st.posts.at(-1).by === 'Josh', JSON.stringify(st.posts.at(-1)));
});
await step('owner: Dench bread order — disclosure, adjust and copy; nothing sent', async () => {
  await o.getByRole('button', { name: 'Home' }).tap();
  await o.getByRole('button', { name: /Dench bread order/ }).tap();
  await o.getByText(/based on 4 Fri deliveries in the last 8 weeks/).waitFor();
  const t = await o.locator('#app').innerText();
  expect(/invoice dates \(no delivery date is recorded/.test(t) && /standing order/.test(t) && /Nothing is sent/.test(t), 'disclosure');
  const before = st.posts.length;
  await o.locator('tr', { hasText: 'Sourdough 800' }).locator('input[inputmode="numeric"]').first().fill('2');
  expect(await o.inputValue('#bq-sourdough_800') === '3', 'left over not applied');
  await o.locator('tr', { hasText: 'Sourdough 800' }).locator('input[type="checkbox"]').check();
  expect(await o.inputValue('#bq-sourdough_800') === '4', 'sold out early not applied');
  await o.fill('#bq-rye_500', '1');
  await o.locator('#bq-rye_500').dispatchEvent('input');
  await o.getByRole('button', { name: 'Copy order list' }).tap();
  await o.locator('#bcp').getByText(/Nothing has been sent|Dench — for/).first().waitFor();
  expect(st.posts.length === before, 'something was posted');
  if (shots) await o.screenshot({ path: shots + '/smoke-pilots-bread.png', fullPage: true });
});
await step('no page or console errors', async () => expect(!errors.length, errors.join(' | ')));
await step('no request reached a production service (all answered locally)', async () => expect(!st.offPage.production.length, st.offPage.production.join(' | ')));
await browser.close();

for (const [s, n] of results) console.log(`${s}: ${n}`);
const failed = results.filter(r => r[0] !== 'pass').length;
console.log(`${results.length - failed} passed, ${failed} failed`);
console.log('stubbed non-app hosts:', [...new Set(st.offPage.other)].join(', ') || 'none');
process.exit(failed ? 1 : 0);
