#!/usr/bin/env node
// Browser smoke for Customer enquiries (v39, 7 Dec 2026; built from smoke-remove.mjs), end to end against a DISPOSABLE
// local PostgreSQL: real Chromium at iPad landscape (1180x820, touch) with index.html from this repo; /enquiries,
// /order-requests and /order-items/search run through the real Edge route code (enquiries.ts, ordering.ts) and the real
// database functions (ordering v1 + 20261217_customer_enquiries) in a fresh local database. Other app requests get empty
// synthetic replies; any Supabase host is refused and fails the run. Synthetic customers, phones and items only.
//   PGHOST=/tmp PGPORT=54329 PGUSER=postgres node --experimental-strip-types scripts/smoke-enquiries.mjs [screenshot-dir]
import { createRequire } from 'node:module';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { enquiryRoute } from '../supabase/functions/delivery-app/enquiries.ts';
import { orderRoute } from '../supabase/functions/delivery-app/ordering.ts';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const page_ = fileURLToPath(new URL('../index.html', import.meta.url));
const dbdir = fileURLToPath(new URL('../db/', import.meta.url));
const shots = process.argv[2];
if (!/^(\/tmp|localhost|127\.0\.0\.1)$/.test(process.env.PGHOST || '')) { console.error('Set PGHOST to a local disposable server (/tmp or localhost).'); process.exit(2); }

const DB = 'poppies_enquiries_smoke', NOW = '2026-12-07T22:15:00Z';   // Tue 8 Dec 2026 9:15am Melbourne (AEDT)
const psql = (sql) => execFileSync('psql', ['-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1', '-d', DB, '-c', sql], { encoding: 'utf8' }).trim();
const psqlFile = (f, one = true) => execFileSync('psql', ['-X', '-q', '-v', 'ON_ERROR_STOP=1', ...(one ? ['-1'] : []), '-d', DB, '-f', dbdir + f], { encoding: 'utf8' });
execFileSync('dropdb', ['--if-exists', DB]); execFileSync('createdb', [DB]);
psqlFile('tests/local/ordering_base.sql', false);
psqlFile('migrations/20261130_ordering_v1_01.sql');
for (const f of ['20261207_shift_notes', '20261208_shift_notes_use_soon_item', '20261209_shift_notes_use_soon_optional_text', '20261213_calendar_notes', '20261215_calendar_shift_notes', '20261216_remove_notes', '20261217_customer_enquiries']) psqlFile(`migrations/${f}.sql`);

const lit = (v) => v === null || v === undefined ? 'null' : typeof v === 'object' ? `'${JSON.stringify(v).replace(/'/g, "''")}'::jsonb`
  : typeof v === 'number' || typeof v === 'boolean' ? String(v) : `'${String(v).replace(/'/g, "''")}'`;
const NOW_FNS = /^customer_enquir/;
let clock = NOW;
const rpc = async (fn, args) => {
  const a = { ...args }; if (NOW_FNS.test(fn)) a.p_now = clock;
  try {
    const out = psql(`select ${fn}(${Object.entries(a).map(([k, v]) => `${k} => ${lit(v)}${k === 'p_now' ? '::timestamptz' : ''}`).join(', ')})`);
    return { data: out ? JSON.parse(out) : null, error: null };
  } catch (e) { return { data: null, error: { message: String(e.message).split('\n')[0] } }; }
};
const STAFF = ['Fern', 'Rach', 'Hen', 'George', 'Talia', 'Greta', 'Deb', 'Josh'];
const staff = async () => STAFF;
psql(`update app_config set value = '${STAFF.join(',')}' where key = 'delivery_staff_names'`);
psql(`insert into stock_items (name, department) values ('Honey Raw 1kg (synthetic)', 'Grocer'), ('Olive oil 4L (synthetic)', 'Grocer'),
  ('Candle soy large (synthetic)', 'Gift Store'), ('Potting mix 25L (synthetic)', 'Garden'), ('Honey comb 300g (synthetic)', 'Grocer')`);
const item = (n) => Number(psql(`select id from stock_items where name like '${n}%'`));
// seed (as staff would, through the same functions, on Sun 6 Dec)
clock = '2026-12-06T00:30:00Z';
await rpc('order_request_add', { p_body: { stock_item_id: item('Olive oil') }, p_op_id: crypto.randomUUID(), p_by: 'Hen' });
const add = (by, body) => rpc('customer_enquiry_add', { p_op_id: crypto.randomUUID(), p_body: body, p_by: by, p_owner: false });
await add('Greta', { kind: 'stocked', stock_item_id: item('Candle soy'), qty: '3', customer_name: 'Pat (synthetic)', customer_phone: '0400 000 111', note: 'Christmas gifts, wants them by the 20th' });
await add('Deb', { kind: 'source', item_text: 'Large blue glazed pot, about 60cm across', customer_name: 'Lee (synthetic)', customer_phone: '0400 000 222' });
const e3 = (await add('Talia', { kind: 'stocked', stock_item_id: item('Potting mix'), qty: '10 bags' })).data.body.enquiry.id;
await rpc('customer_enquiry_set_status', { p_id: e3, p_status: 'on_order', p_by: 'Talia', p_owner: false });
clock = NOW;

async function deliveryApp(method, path, url, body, owner) {
  const read = async () => body;
  if (path === '/enquiries' || path.startsWith('/enquiries/')) { const r = await enquiryRoute(rpc, method, path, read, staff, owner); return [r.status, r.body]; }
  if (path.startsWith('/order-')) { const r = await orderRoute(rpc, method, path, url, read, staff, owner); return [r.status, r.body]; }
  if (path === '/shift') return [200, { labels_ready: [], counts_done: [], low_arrived_today: [], tags_done_today: 0 }];
  return [200, { owner, staff: STAFF, cards: [], recent: [], months: [], items: [], open: [], done_today: [] }];
}

const results = [], errors = [], prod = [];
const step = async (name, fn) => { try { await fn(); results.push(['pass', name]); } catch (e) { results.push(['FAIL', name + ': ' + String(e.message).split('\n')[0]]); } };
const expect = (c, m) => { if (!c) throw new Error(m); };
const browser = await chromium.launch({ args: ['--lang=en-AU'] });
async function open(owner, viewport = { width: 1180, height: 820 }) {
  const ctx = await browser.newContext({ viewport, hasTouch: true, isMobile: true, deviceScaleFactor: 2, locale: 'en-AU', timezoneId: 'Australia/Melbourne' });
  await ctx.route('**/*', async (route) => {
    const req = route.request(), url = new URL(req.url());
    if (url.protocol === 'file:' || url.protocol === 'data:') return route.continue();
    const body = req.postData() ? JSON.parse(req.postData()) : null;
    const answer = (r) => route.fulfill({ status: r[0], contentType: 'application/json', body: JSON.stringify(r[1]) });
    if (url.pathname.includes('/functions/v1/delivery-app')) return answer(await deliveryApp(req.method(), url.pathname.replace(/^.*\/delivery-app/, ''), url, body, !!req.headers()['x-owner-key']));
    if (url.pathname.includes('/functions/v1/')) return answer([200, { cards: [] }]);
    if (/supabase\.(co|in)$/.test(url.hostname)) { prod.push(req.method() + ' ' + url.host + url.pathname); return route.abort(); }
    return route.fulfill({ status: 200, contentType: req.resourceType() === 'stylesheet' ? 'text/css' : 'text/plain', body: '' });
  });
  const p = await ctx.newPage();
  await p.clock.setFixedTime(new Date(NOW));
  p.on('pageerror', e => errors.push(String(e)));
  p.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
  await p.goto('file://' + page_ + '#key=' + 'd'.repeat(48) + (owner ? '&owner=' + 'e'.repeat(48) : ''));
  return p;
}
const shot = async (p, name) => {
  if (!shots) return;
  await p.addStyleTag({ content: 'body{position:relative}#tabs{position:absolute!important}' });
  await p.screenshot({ path: `${shots}/${name}.png`, fullPage: true });
  await p.addStyleTag({ content: 'body{position:static}#tabs{position:fixed!important}' });
};
const nameBtn = (p, n) => p.locator('#app .grid button.big', { hasText: new RegExp(`^${n}$`) });
const card = (p, text) => p.locator('#enqlist .card').filter({ hasText: text });

const p = await open(false);
await step('Stock tab: Customer enquiries under Running low, arrived/open/on order cards', async () => {
  await p.locator('#tab-stock').tap();
  await p.locator('#enqlist .card').first().waitFor();
  expect(await p.locator('#enqlist > .card').count() === 3, 'three open');
  expect(await card(p, 'Pat (synthetic)').locator('a[href="tel:0400000111"]').count() === 1, 'phone link');
  await shot(p, 'enq-1-stock-tab');
});
await step('Add: order an item we stock (Honey), with name, phone and note -> also on Running low', async () => {
  await p.getByRole('button', { name: 'Add customer enquiry' }).tap();
  await p.getByRole('button', { name: /Order an item we stock/ }).tap();
  await p.locator('#ef-q').fill('honey raw');
  await p.locator('#ef-res button.big').first().tap();
  await p.locator('#ef-qty').fill('2');
  await p.locator('#ef-name').fill('Sam (synthetic)');
  await p.locator('#ef-phone').fill('0400 000 333');
  await p.locator('#ef-note').fill('Will collect Saturday');
  await shot(p, 'enq-2-add-stocked');
  await nameBtn(p, 'Fern').tap();
  await p.locator('.note.ok', { hasText: 'The item is on Running low for Josh too.' }).waitFor();
  await p.locator('#lowlist').getByText('Honey Raw 1kg').waitFor();
  expect(await card(p, 'Sam (synthetic)').count() === 1, 'new card');
  await shot(p, 'enq-3-saved');
});
await step('Add: find something new, words only', async () => {
  await p.getByRole('button', { name: 'Add customer enquiry' }).tap();
  await p.getByRole('button', { name: /Find something new/ }).tap();
  await p.locator('#ef-text').fill('Gluten-free Christmas pudding');
  await shot(p, 'enq-4-add-new');
  await nameBtn(p, 'Rach').tap();
  await p.locator('.note.ok', { hasText: 'Enquiry saved.' }).waitFor();
  expect(await card(p, 'Gluten-free Christmas pudding').getByText('No customer details').count() === 1, 'no details shown');
});
await step('Step: Potting mix On order -> Arrived by Hen (sorts first, amber)', async () => {
  await card(p, 'Potting mix').getByRole('button', { name: 'Arrived' }).tap();
  await p.getByRole('heading', { name: /Mark as Arrived/ }).waitFor();
  await shot(p, 'enq-5-step-name');
  await nameBtn(p, 'Hen').tap();
  await p.locator('.note.ok', { hasText: 'Marked as Arrived' }).waitFor();
  expect((await p.locator('#enqlist > .card').first().textContent()).includes('Potting mix'), 'arrived first');
});
await step('Step: Potting mix Done -> folded under Finished', async () => {
  await card(p, 'Potting mix').getByRole('button', { name: /Done/ }).tap();
  await nameBtn(p, 'Talia').tap();
  await p.locator('.note.ok', { hasText: 'Marked as Done' }).waitFor();
  await p.getByText('Finished in the last 2 weeks (1)').waitFor();
});
await step('Remove: Deb\'s pot enquiry offers only Deb', async () => {
  await card(p, 'blue glazed pot').getByRole('button', { name: 'Remove' }).tap();
  const names = await p.locator('#app .grid button.big').allTextContents();
  expect(names.join() === 'Deb', 'names ' + names);
  await shot(p, 'enq-6-remove');
  await nameBtn(p, 'Deb').tap();
  await p.locator('.note.ok', { hasText: 'Enquiry removed.' }).waitFor();
  expect(await card(p, 'blue glazed pot').count() === 0, 'still listed');
  await p.locator('#tabs').scrollIntoViewIfNeeded();
  await shot(p, 'enq-7-after');
});
await p.context().close();
const db = psql(`select (select count(*) from customer_enquiries) || ',' || (select count(*) from customer_enquiries where removed_at is not null) || ',' || (select count(*) from order_requests) || ',' || (select count(*) from order_requests where note ~ 'synthetic|0400')`);
await step('database: 5 enquiries, 1 removed; 4 Running low requests, none with customer details', async () => expect(db === '5,1,4,0', db));
await step('no page errors, no Supabase requests', async () => { expect(!errors.length, errors.join(' | ')); expect(!prod.length, prod.join()); });
await browser.close();
execFileSync('dropdb', ['--if-exists', DB]);
for (const [r, n] of results) console.log(`${r}: ${n}`);
const failed = results.filter(r => r[0] !== 'pass').length;
console.log(failed ? `${failed} FAILED` : `ALL ${results.length} OK`);
process.exit(failed ? 1 : 0);
