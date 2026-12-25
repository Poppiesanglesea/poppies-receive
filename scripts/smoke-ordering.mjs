#!/usr/bin/env node
// Synthetic browser smoke for supplier ordering v1 (30 Nov 2026). Real Chromium at iPad size (820x1180, touch),
// index.html from this repo, the delivery-app API mocked in-page (synthetic data; no network, no keys, no Supabase).
//   node scripts/smoke-ordering.mjs [screenshot-dir]
// Needs Playwright with Chromium (not a repo dependency). Exits 1 on any failed step or page error.
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const page_ = fileURLToPath(new URL('../index.html', import.meta.url));
const shots = process.argv[2];

const inMin = (m) => new Date(Date.now() + m * 60000).toISOString();
const REQ = (id, name, by, extra = {}) => ({ id, name, supplier: 'Supplier A', requested_by: by, requested_at: inMin(-90), status: 'open', ...extra });
const state = {
  requests: [REQ(11, 'Granola', 'Fern', { stock_item_id: 4, qty_hint: '1 left' })],
  posts: [],
  schedules: [{ supplier: 'Supplier A', orphan: false, order_days: ['Mon'], cutoff_local: '13:00', order_channel: 'ordermentum', missing: ['delivery_days', 'departments', 'schedule_confirmed_on'] },
              { supplier: 'Supplier B', orphan: false, missing: ['order_days', 'cutoff_local', 'order_channel', 'delivery_days', 'departments', 'schedule_confirmed_on'] }],
};
const due = () => ({ date: '2026-12-07', unscheduled: [], suppliers: [
  { supplier: 'Supplier A', cutoff_at: inMin(130.5), cutoff_local: '13:00:00', order_channel: 'ordermentum', min_order_value: 100, basket_estimate: 20, basket_lines: 1,
    sheet_built_at: inMin(-12), schedule_confirmed_on: null, lines: [
      { source: 'suggested', stock_item_id: 2, name: 'Honey jar', needs_order: true, order_packs: 2, pack_label: '2 x 6', planning_basis: 'stock', requests: [] },
      { source: 'both', stock_item_id: 4, name: 'Granola', needs_order: false, planning_basis: 'purchase_history', check_count: true,
        hold_reason: 'Limited delivery history — choose quantity manually', requests: state.requests.filter(r => r.stock_item_id === 4 && r.status === 'open') },
      ...state.requests.filter(r => !r.stock_item_id && r.status === 'open').map(r => ({ source: 'staff', stock_item_id: null, name: r.name, requests: [r] })) ] } ] });

// Josh tab "Needs your attention" (v51), in the shape attention.ts sends: one job waiting, everything else clear.
const clear = { state: 'ok', count: 0, items: [] };
const attention = () => ({ ok: true, as_of: inMin(0), claims: clear, pricing: { ...clear, engine_pending_over_3_days: 0 },
  overdue: { state: 'attention', count: 1, items: [{ supplier: 'Supplier A', what: 'Practice job', kind: 'tag', age_days: 5, id: 7, source_id: 's1' }] },
  automations: clear, unusual: { ...clear, sales_checked: true } });
const unmocked = [];   // routes the page asked for that api() has no answer to

function api(method, path, body) {
  if (method === 'GET' && path === '/owner/attention') return [200, attention()];
  if (method === 'GET' && path === '/owner/grocer-inbox') return [200, { items: [] }];
  if (method === 'GET' && path === '/owner/aged-jobs') return [200, { days: 4, total: 0, jobs: [] }];
  if (method === 'GET' && path === '/shift') return [200, { labels_ready: [], counts_done: [], low_arrived_today: [], tags_done_today: 0 }];
  if (method === 'GET' && path === '/enquiries') return [200, { open: [], finished: [], staff: ['Fern','Rach'] }];
  if (method === 'GET' && ['/owner/needs','/owner/awaiting','/owner/awaiting-retail'].includes(path)) return [200, []];
  if (path === '/recent') return [200, { owner: true, items: [] }];
  if (path.startsWith('/recent-deliveries')) return [200, { recent: [], months: [] }];
  if (path === '/deliveries' || path === '/retail-lines') return [200, { owner: true, staff: ['Fern', 'Rach'], cards: [] }];
  if (path === '/notes') return [200, { owner: true, staff: ['Fern', 'Rach'], today: '2026-12-05', open: [], done_today: [] }];   // Notes for next shift (v29) on Today
  if (path === '/order-requests' && method === 'GET') return [200, { owner: true, staff: ['Fern', 'Rach'], requests: state.requests.filter(r => r.status === 'open') }];
  if (path.startsWith('/order-items/search')) return [200, [{ stock_item_id: 1, name: 'Oat milk 1L', department: 'Cafe', supplier: 'Supplier A', open_request: null },
    { stock_item_id: 4, name: 'Granola', department: 'Grocer', supplier: 'Supplier A', open_request: state.requests[0] }]];
  if (path === '/order-requests' && method === 'POST') {
    state.posts.push(body);
    const r = REQ(20 + state.posts.length, body.free_text || 'Oat milk 1L', body.by, { stock_item_id: body.stock_item_id ?? null, qty_hint: body.qty_hint || null });
    state.requests.push(r);
    return [200, { ok: true, request: r }];
  }
  if (path === '/garden/unmatched' && method === 'GET') return [200, { ok: true, reports: [] }];   // Josh tab "garden: can't find it" count (Garden lookup, v30)
  if (path.startsWith('/today')) return [200, { ok: true, parts: {} }];   // Today in one request (v36): empty, so each part loads on its own
  if (path === '/claims' && method === 'GET') return [200, { owner: true, staff: ['Fern', 'Rach'], claims: [] }];   // Josh tab "supplier claims" count (5 Dec review)
  if (path.startsWith('/owner/due-today')) return [200, due()];
  const m = path.match(/^\/owner\/order-requests\/(\d+)\/status$/);
  if (m) { state.posts.push(body); const r = state.requests.find(x => x.id === Number(m[1])); r.status = body.status; return [200, { ok: true, request: { ...r } }]; }
  if (path === '/owner/supplier-schedules' && method === 'GET') return [200, state.schedules];
  if (path === '/owner/supplier-schedules') {
    state.posts.push(body);
    const i = state.schedules.findIndex(s => s.supplier === body.supplier);
    state.schedules[i] = { ...state.schedules[i], ...body, missing: ['delivery_days', 'departments', 'schedule_confirmed_on'].filter(k => !body[k]) };
    return [200, { ok: true, schedule: state.schedules[i] }];
  }
  if (path.startsWith('/calendar?')) return [200, { ok: true, owner: true, staff: ['Fern', 'Rach'], use_by: [], notes: [], deliveries: {}, suppliers: [] }];   // Today's Coming up (v35)
  unmocked.push(method + ' ' + path);
  return [404, { error: 'not found' }];
}

const results = [], errors = [];
const step = async (name, fn) => { try { await fn(); results.push(['pass', name]); } catch (e) { results.push(['FAIL', name + ': ' + String(e.message).split('\n')[0]]); } };
const expect = (cond, msg) => { if (!cond) throw new Error(msg); };

const browser = await chromium.launch();
const ctx = await browser.newContext({ viewport: { width: 820, height: 1180 }, hasTouch: true, isMobile: true, deviceScaleFactor: 1 });
await ctx.grantPermissions(['clipboard-read', 'clipboard-write']).catch(() => {});
const page = await ctx.newPage();
page.on('pageerror', (e) => errors.push(String(e)));
page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
// Every request is answered here; none reaches the network (4 Dec 2026: the owner home page also calls owner-cafe-lines,
// which the earlier version let through to the real service). delivery-app gets the mock API above; the other owner
// services get empty answers; anything else on a Supabase host is refused and fails the run; other hosts (fonts, CDN)
// get an empty reply and are recorded.
const offPage = { production: [], other: [] };
await ctx.route('**/*', async (route) => {
  const req = route.request(), url = new URL(req.url());
  if (url.protocol === 'file:' || url.protocol === 'data:') return route.continue();
  if (url.pathname.includes('/functions/v1/delivery-app')) {
    const [status, body] = api(req.method(), url.pathname.replace(/^.*\/delivery-app/, '') + url.search, req.postData() ? JSON.parse(req.postData()) : null);
    return route.fulfill({ status, contentType: 'application/json', body: JSON.stringify(body), headers: { 'access-control-allow-origin': '*' } });
  }
  if (url.pathname.includes('/functions/v1/owner-cafe-lines')) return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ cards: [] }) });
  if (url.pathname.includes('/functions/v1/owner-tag-price')) return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true }) });
  if (/supabase\.(co|in)$/.test(url.hostname)) { offPage.production.push(req.method() + ' ' + url.host + url.pathname); return route.abort(); }
  offPage.other.push(url.host);
  return route.fulfill({ status: 200, contentType: req.resourceType() === 'stylesheet' ? 'text/css' : 'text/plain', body: '' });
});
await page.goto('file://' + page_ + '#key=' + 'd'.repeat(48) + '&owner=' + 'e'.repeat(48));
const text = () => page.locator('#app').innerText();

const guide = await page.evaluate(() => ORDER_GUIDE_ENABLED);
await step('Stock requests remain available on Josh', async () => {
  await page.getByRole('button', { name: 'Stock', exact: true }).waitFor();
  await page.getByRole('button', { name: 'Josh', exact: true }).tap();
  if (guide) await page.getByRole('button', { name: /orders due today/ }).waitFor();
  else {
    expect(!await page.locator('#due-btn,button[onclick="calScreen()"]').count(), 'unverified tools visible');
    await page.locator('#requests-btn').tap();
    await page.locator('#stock-head').waitFor();
  }
});
await step('Josh tab: "Needs your attention" shows its answer, not a failed check', async () => {
  await page.getByRole('button', { name: 'Josh', exact: true }).tap();
  const box = page.locator('#owner-attention');
  await box.getByText('Staff jobs open 4+ days · 1').waitFor();
  expect(!/Couldn’t check|All clear/.test(await box.innerText()), await box.innerText());
});
await step('Running low: type, tap the product, tap a name -> saved (2 taps after search)', async () => {
  await page.getByRole('button', { name: 'Stock', exact: true }).tap();
  await page.fill('#lowq', 'oat');
  await page.getByRole('button', { name: /Oat milk 1L/ }).tap();
  await page.fill('#low-qty', '2 left');
  await page.getByRole('button', { name: 'Rach' }).tap();
  await page.getByText('Added to the list').waitFor();
  const p = state.posts.at(-1);
  expect(p.stock_item_id === 1 && p.by === 'Rach' && p.qty_hint === '2 left' && /^[0-9a-f-]{36}$/.test(p.op_id), 'posted ' + JSON.stringify(p));
  if (shots) await page.screenshot({ path: shots + '/smoke-low-added.png' });
});
await step('Running low: an item already on the list says so and saves nothing', async () => {
  const n = state.posts.length;
  await page.getByRole('button', { name: 'Add another' }).tap();
  await page.fill('#lowq', 'gran');
  await page.getByRole('button', { name: /Granola.*Already on the list/s }).tap();
  await page.getByText('Already on the list').first().waitFor();
  expect(state.posts.length === n, 'a POST was sent');
});
await step('Running low: "Not listed?" free text with a department', async () => {
  await page.getByRole('button', { name: 'Add another' }).tap();
  await page.fill('#lowq', 'Paper bags');
  await page.getByRole('button', { name: /Not listed/ }).tap();
  await page.getByRole('button', { name: 'Grocer' }).tap();
  await page.getByRole('button', { name: 'Fern' }).tap();
  await page.getByText('Added to the list').waitFor();
  const p = state.posts.at(-1);
  expect(p.free_text === 'Paper bags' && p.department === 'Grocer', 'posted ' + JSON.stringify(p));
});
if (guide) {
await step('board: countdown, hold reason, who asked, snapshot age', async () => {
  await page.evaluate(() => dueScreen(0));
  await page.getByText(/closes in 2h 1\dm/).waitFor();
  const t = await text();
  expect(/Limited delivery history/.test(t), 'hold reason');
  expect(/Fern/.test(t) && /Paper bags/.test(t), 'requests');
  expect(/Stock suggestions as at .*12 min ago/.test(t), 'snapshot age');
  if (shots) await page.screenshot({ path: shots + '/smoke-board.png', fullPage: true });
});
await step('board: nudge + and copy order (staff items to confirm)', async () => {
  await page.locator('.qty button', { hasText: '+' }).first().tap();
  await page.getByRole('button', { name: 'Copy order' }).first().tap();
  await page.getByText('Copied.').waitFor({ timeout: 3000 }).catch(() => {});
  const copied = await page.evaluate(() => orderText(DUE.suppliers.findIndex(s => s.supplier === 'Supplier A')));
  expect(/- 3 x 2 x 6 Honey jar/.test(copied) && /Granola \(qty to confirm\)/.test(copied) && /Paper bags \(qty to confirm\)/.test(copied), copied);
});
await step('board: cancel the Paper bags request -> off the board, countdown still ticking', async () => {
  const row = page.locator('tr', { hasText: 'Paper bags' });
  await row.getByRole('button', { name: 'Cancel' }).tap();
  await page.getByText('Request cancelled and taken off the list.').waitFor();
  expect(!/Paper bags/.test(await text()), 'still shown');
  expect(await page.evaluate(() => SCREEN) === 'due', 'screen marker');
});
await step('Tomorrow toggle loads the next Melbourne date', async () => {
  await page.getByRole('button', { name: 'Tomorrow' }).tap();
  await page.getByText(/Orders due tomorrow/).waitFor();
});
await step('calendar: missing fields highlighted, edit and save', async () => {
  await page.getByRole('button', { name: 'Supplier calendar' }).tap();
  await page.getByText(/0 of 2 regular suppliers complete/).waitFor();
  expect(await page.locator('td.miss').count() >= 7, 'missing cells');
  await page.locator('tr', { hasText: 'Supplier B' }).tap();
  await page.locator('#order_days-Wed').tap();
  await page.fill('#cal-cut', '16:00');
  await page.selectOption('#cal-ch', 'email');
  await page.getByRole('button', { name: 'Save' }).tap();
  await page.getByText('Saved Supplier B.').waitFor();
  const p = state.posts.at(-1);
  expect(p.supplier === 'Supplier B' && p.order_days.join() === 'Wed' && p.cutoff_local === '16:00' && p.order_channel === 'email', JSON.stringify(p));
  if (shots) await page.screenshot({ path: shots + '/smoke-calendar.png', fullPage: true });
});
 } else {
  await step('Parked ordering tools cannot open or copy a draft', async () => {
    const before=await text();
    await page.evaluate(()=>Promise.all([dueScreen(),calScreen(),copyOrder(0)]));
    expect(before===await text(),'parked tools changed the screen');
  });
}
await step('every app request has a stand-in answer', async () => expect(!unmocked.length, 'add to api(): ' + [...new Set(unmocked)].join(' | ')));
await step('no page errors or console errors', async () => expect(!errors.length, errors.join(' | ')));
await step('no request reached a production service (all answered locally)', async () => expect(!offPage.production.length, offPage.production.join(' | ')));
await browser.close();

for (const [s, n] of results) console.log(`${s}: ${n}`);
const failed = results.filter(r => r[0] !== 'pass').length;
console.log(`${results.length - failed} passed, ${failed} failed`);
console.log('stubbed non-app hosts:', [...new Set(offPage.other)].join(', ') || 'none');
process.exit(failed ? 1 : 0);
