#!/usr/bin/env node
// Synthetic browser smoke for Notes for next shift (v29, 5 Dec 2026). Real Chromium at iPad landscape (1180x820, touch)
// with index.html from this repo and the clock fixed at Sat 5 Dec 2026 3:30pm Melbourne. Every request is answered
// in-page with synthetic data; any Supabase host is refused and fails the run; other hosts (fonts) get an empty reply.
// No network, no keys, no production data.
//   node scripts/smoke-notes.mjs [screenshot-dir]
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const page_ = fileURLToPath(new URL('../index.html', import.meta.url));
const shots = process.argv[2];

const PHOTO = 'https://signed.example/notes/syn.jpg?token=t';
const N = (o) => ({ department: null, use_by: null, item: null, qty: null, has_photo: false, photo_url: null, created_by: 'Fern',
  created_at: '2026-12-05T03:40:00Z', pinned: false, done_by: null, done_at: null, urgent: false, state: 'open', ...o });
const st = { posts: [], next: 20, offPage: { production: [], other: [] },
  open: [
    N({ id: 1, kind: 'use_soon', department: 'Cafe', body: 'Open tub of ricotta on the top shelf of the café fridge', use_by: '2026-12-05', item: 'Ricotta 1kg (synthetic)', qty: 1,
        urgent: true, has_photo: true, photo_url: PHOTO, created_by: 'Rach', created_at: '2026-12-04T23:15:00Z' }),
    N({ id: 2, kind: 'use_soon', department: 'Grocer', body: 'Strawberries going soft, put on the half-price shelf', use_by: '2026-12-06', item: 'Strawberries punnet (synthetic)', qty: 6 }),
    N({ id: 3, kind: 'unfinished', department: 'Garden', body: 'Repriced the front row of pots, back row still to do', created_by: 'Rach', created_at: '2026-12-05T01:05:00Z' }),
    N({ id: 4, kind: 'heads_up', department: 'Gift Store', body: 'Courier picking up the return on Monday, box is behind the counter', pinned: true, created_at: '2026-12-03T22:30:00Z' }),
    N({ id: 5, kind: 'heads_up', body: 'Till 2 drawer is sticking, give it a firm push', created_at: '2026-12-05T02:20:00Z' }),
  ],
  done: [N({ id: 6, kind: 'unfinished', body: 'Bins out for Monday pickup', done_by: 'Rach', done_at: '2026-12-05T04:10:00Z', state: 'done_today' })] };
const HIST = { today: '2026-12-05', from: '2026-11-05', notes: [
  N({ id: 6, kind: 'unfinished', body: 'Bins out for Monday pickup', done_by: 'Rach', done_at: '2026-12-05T04:10:00Z', state: 'done_today' }),
  N({ id: 9, kind: 'use_soon', department: 'Cafe', body: 'Half a tray of sourdough from Friday', use_by: '2026-12-04', item: 'Sourdough loaf (synthetic)', state: 'expired', created_at: '2026-12-03T21:00:00Z' }),
  N({ id: 8, kind: 'heads_up', body: 'Wifi was down this morning, came back at 10', state: 'expired', created_by: 'Rach', created_at: '2026-12-01T22:00:00Z' }),
  N({ id: 7, kind: 'unfinished', department: 'Garden', body: 'Water the seedlings on the back table', done_by: 'Fern', done_at: '2026-12-02T05:30:00Z', state: 'done', created_at: '2026-12-02T01:00:00Z' })] };
function deliveryApp(method, path, body, owner) {
  if (path === '/notes' && method === 'GET') return [200, { owner, staff: ['Fern', 'Rach'], today: '2026-12-05', open: st.open, done_today: st.done }];
  if (path === '/notes/history') return owner ? [200, HIST] : [403, { ok: false, code: 'owner_only', error: 'owner only' }];
  if (path === '/notes' && method === 'POST') {
    st.posts.push({ path, body });
    const n = N({ id: st.next++, kind: body.kind, department: body.department || null, body: body.body, use_by: body.use_by || null,
      item: body.stock_item_id ? 'Milk 2L (synthetic)' : body.item_text || null, qty: body.qty ?? null, has_photo: !!body.photo, photo_url: body.photo ? PHOTO : null,
      created_by: body.by, created_at: '2026-12-05T04:30:00Z', urgent: body.use_by === '2026-12-05' });
    st.open = [...st.open, n].sort((a, b) => ({ use_soon: 0, unfinished: 1, heads_up: 2 }[a.kind] - { use_soon: 0, unfinished: 1, heads_up: 2 }[b.kind]) || String(a.use_by).localeCompare(String(b.use_by)));
    return [200, { ok: true, note: n }];
  }
  const m = path.match(/^\/notes\/(\d+)\/(done|pin)$/);
  if (m && method === 'POST') {
    st.posts.push({ path, body });
    const n = st.open.find(x => x.id === Number(m[1]));
    if (m[2] === 'done') { st.open = st.open.filter(x => x !== n); st.done = [{ ...n, done_by: body.by, done_at: '2026-12-05T04:31:00Z', state: 'done_today' }, ...st.done]; }
    else n.pinned = body.pinned;
    return [200, { ok: true, note: n }];
  }
  if (path.startsWith('/order-items/search')) return [200, [{ stock_item_id: 77, name: 'Milk 2L (synthetic)', department: 'Cafe', supplier: 'Dairy Test' },
    { stock_item_id: 78, name: 'Oat milk 1L (synthetic)', department: 'Cafe', supplier: 'Dairy Test' }]];
  if (path === '/deliveries') return [200, { owner, staff: ['Fern', 'Rach'], cards: [] }];
  if (path === '/recent') return [200, { owner, items: [] }];
  return [200, { owner, staff: ['Fern', 'Rach'], cards: [], recent: [], months: [], items: [] }];
}
const SVG = `<svg xmlns="http://www.w3.org/2000/svg" width="400" height="400"><rect width="400" height="400" fill="#e9f0eb"/><rect x="90" y="140" width="220" height="150" rx="16" fill="#fff" stroke="#3f6b4e" stroke-width="8"/><text x="200" y="230" font-size="40" text-anchor="middle" fill="#3f6b4e" font-family="sans-serif">photo</text></svg>`;

const results = [], errors = [];
const step = async (name, fn) => { try { await fn(); results.push(['pass', name]); } catch (e) { results.push(['FAIL', name + ': ' + String(e.message).split('\n')[0]]); } };
const expect = (c, m) => { if (!c) throw new Error(m); };
const browser = await chromium.launch({ args: ['--lang=en-AU'] });
async function open(owner) {
  const ctx = await browser.newContext({ viewport: { width: 1180, height: 820 }, hasTouch: true, isMobile: true, deviceScaleFactor: 2, locale: 'en-AU', timezoneId: 'Australia/Melbourne' });
  await ctx.route('**/*', async (route) => {
    const req = route.request(), url = new URL(req.url());
    if (url.protocol === 'file:' || url.protocol === 'data:') return route.continue();
    if (url.host === 'signed.example') return route.fulfill({ status: 200, contentType: 'image/svg+xml', body: SVG });
    const body = req.postData() ? JSON.parse(req.postData()) : null;
    const answer = (r) => route.fulfill({ status: r[0], contentType: 'application/json', body: JSON.stringify(r[1]) });
    // slow first Today load (5 Dec race): hold /notes and /deliveries so Add a note opens before any staff names arrive
    if (st.holdMs && url.pathname.includes('/functions/v1/delivery-app') && req.method() === 'GET' && /\/(notes|deliveries)$/.test(url.pathname)) await new Promise(r => setTimeout(r, st.holdMs));
    if (url.pathname.includes('/functions/v1/delivery-app')) return answer(deliveryApp(req.method(), url.pathname.replace(/^.*\/delivery-app/, '') + url.search, body, !!req.headers()['x-owner-key']));
    if (url.pathname.includes('/functions/v1/owner-cafe-lines')) return answer([200, { cards: [] }]);
    if (/supabase\.(co|in)$/.test(url.hostname)) { st.offPage.production.push(req.method() + ' ' + url.host + url.pathname); return route.abort(); }
    st.offPage.other.push(url.host);
    return route.fulfill({ status: 200, contentType: req.resourceType() === 'stylesheet' ? 'text/css' : 'text/plain', body: '' });
  });
  const p = await ctx.newPage();
  await p.clock.setFixedTime(new Date('2026-12-05T04:30:00Z'));   // Sat 5 Dec 3:30pm Melbourne
  p.on('pageerror', e => errors.push(String(e)));
  p.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
  await p.goto('file://' + page_ + '#key=' + 'd'.repeat(48) + (owner ? '&owner=' + 'e'.repeat(48) : ''));
  return p;
}
// Full-page shots: the fixed tab bar is drawn once, at the bottom of the page, instead of across the middle.
const shot = async (p, name) => {
  if (!shots) return;
  await p.addStyleTag({ content: 'body{position:relative}#tabs{position:absolute!important}' });
  await p.screenshot({ path: `${shots}/${name}.png`, fullPage: true });
  await p.addStyleTag({ content: 'body{position:static}#tabs{position:fixed!important}' });
};

const p = await open(false);
await step('staff Today: Notes for next shift under This shift, ordered, red use-by today, photo, who/when, Done today folded', async () => {
  await p.getByText('Notes for next shift').waitFor();
  await p.locator('#note1 img.nthumb').waitFor();
  const t = await p.locator('#notes').innerText();
  const order = ['ricotta', 'Strawberries', 'Repriced', 'Courier', 'Till 2'].map(s => t.indexOf(s));
  expect(order.every((x, i) => x >= 0 && (i === 0 || x > order[i - 1])), 'order ' + order);
  expect(t.includes('Rach, Sat 10:15am') && t.includes('use by today') && t.includes('Done today (1)'), t.slice(0, 400));
  const border = await p.locator('#note1').evaluate(e => getComputedStyle(e).borderLeftColor);
  expect(border === 'rgb(180, 35, 24)', 'urgent border ' + border);
  expect(await p.getByRole('button', { name: 'Josh', exact: true }).isHidden(), 'Josh tab shown to staff');
  await shot(p, 'staff-1-today-notes');
});
await step('staff add: Use soon with item from the Running low search, qty, photo, department; privacy line; tap name saves', async () => {
  await p.getByRole('button', { name: 'Add a note' }).tap();
  await p.getByText('All staff can read these notes across the shop’s iPads. Leave out anything personal.').waitFor();
  await p.getByRole('button', { name: 'Use soon', exact: true }).tap();
  await p.getByRole('button', { name: 'Café', exact: true }).tap();
  await p.fill('#nf-body', 'Opened 2L milk in the café fridge, use first');
  await p.getByRole('button', { name: 'Tomorrow', exact: true }).tap();
  await p.fill('#nf-q', 'milk');
  await p.getByText('Milk 2L (synthetic)').first().waitFor();
  await p.getByRole('button', { name: /Milk 2L \(synthetic\)/ }).tap();
  await p.fill('#nf-qty', '1');
  const jpeg = await p.evaluate(() => { const c = document.createElement('canvas'); c.width = 1600; c.height = 1200; const g = c.getContext('2d');
    g.fillStyle = '#dbe7df'; g.fillRect(0, 0, 1600, 1200); g.fillStyle = '#3f6b4e'; g.fillRect(500, 300, 600, 600); return c.toDataURL('image/jpeg', 0.8).split(',')[1]; });
  await p.locator('input[type=file]').setInputFiles({ name: 'photo.jpg', mimeType: 'image/jpeg', buffer: Buffer.from(jpeg, 'base64') });
  await p.locator('#app img.nthumb').waitFor();
  expect(await p.inputValue('#nf-body') === 'Opened 2L milk in the café fridge, use first', 'typed text lost on redraw');
  await shot(p, 'staff-2-add-use-soon');
  await p.getByRole('button', { name: 'Fern', exact: true }).tap();
  await p.getByText('Note added. Everyone sees it on Today.').waitFor();
  const b = st.posts.at(-1).body;
  expect(b.kind === 'use_soon' && b.department === 'Cafe' && b.use_by === '2026-12-06' && b.stock_item_id === 77 && b.qty === 1 && b.by === 'Fern'
    && /^data:image\/jpeg;base64,/.test(b.photo) && b.photo.length < 400000, JSON.stringify({ ...b, photo: (b.photo || '').length }));
  await shot(p, 'staff-3-today-after-add');
});
await step('staff add: Heads-up has no use-by, item or qty; checks before sending', async () => {
  await p.getByRole('button', { name: 'Add a note' }).tap();
  await p.getByRole('button', { name: 'Rach', exact: true }).tap();
  await p.getByText(/Pick the type first/).waitFor();
  await p.getByRole('button', { name: 'Heads-up', exact: true }).tap();
  expect(await p.locator('#nf-useby').count() === 0 && await p.locator('#nf-qty').count() === 0, 'use soon fields on a heads-up');
  await p.fill('#nf-body', 'Delivery van blocking the side gate until 4');
  await shot(p, 'staff-4-add-heads-up');
  await p.getByRole('button', { name: 'Rach', exact: true }).tap();
  await p.getByText('Note added. Everyone sees it on Today.').waitFor();
  const b = st.posts.at(-1).body;
  expect(!('use_by' in b) && !('qty' in b) && !('photo' in b) && b.kind === 'heads_up', JSON.stringify(b));
});
await step('staff add (v31): Use soon needs an item; typed words must be picked or sent with Not listed?', async () => {
  const before = st.posts.length;
  await p.getByRole('button', { name: 'Add a note' }).tap();
  await p.getByRole('button', { name: 'Use soon', exact: true }).tap();
  await p.getByText('Search and tap the item. Not in the list? Type it and tap Not listed?').waitFor();
  await p.fill('#nf-body', 'Half jar left in the café fridge');
  await p.getByRole('button', { name: 'Tomorrow', exact: true }).tap();
  await p.getByRole('button', { name: 'Fern', exact: true }).tap();
  await p.getByText('Pick the item: search and tap it, or type it and tap Not listed?').waitFor();
  await p.fill('#nf-q', 'Lemon curd');
  await p.getByRole('button', { name: /Not listed\?/ }).waitFor();
  await p.getByRole('button', { name: 'Fern', exact: true }).tap();
  await p.getByText('Tap the item in the list, or tap Not listed? to use “Lemon curd”.').waitFor();
  expect(st.posts.length === before, 'sent without an item');
  await shot(p, 'staff-7-use-soon-needs-item');
  await p.getByRole('button', { name: /Not listed\?/ }).tap();
  await p.getByText('as typed').waitFor();
  await shot(p, 'staff-8-use-soon-not-listed');
  await p.getByRole('button', { name: 'Fern', exact: true }).tap();
  await p.getByText('Note added. Everyone sees it on Today.').waitFor();
  const b = st.posts.at(-1).body;
  expect(b.kind === 'use_soon' && b.item_text === 'Lemon curd' && !('stock_item_id' in b), JSON.stringify(b));
});
await step('staff Done: tap your name; note folds into Done today', async () => {
  await p.locator('#note3').getByRole('button', { name: 'Done' }).tap();
  await p.getByText('Tick off this note').waitFor();
  await shot(p, 'staff-5-done-name');
  await p.getByRole('button', { name: 'Rach', exact: true }).tap();
  await p.getByText('Ticked off.').waitFor();
  expect(st.posts.at(-1).path === '/notes/3/done' && st.posts.at(-1).body.by === 'Rach', JSON.stringify(st.posts.at(-1)));
  expect(await p.locator('#notes > #note3').count() === 0, 'still open');
  await p.locator('details.ndone summary').tap();
  await p.locator('details.ndone #note3').waitFor();
  await shot(p, 'staff-6-done-today-open');
});
await step('staff Pin: a heads-up can be pinned', async () => {
  await p.locator('#note5').getByRole('button', { name: 'Pin' }).tap();
  await p.getByRole('button', { name: 'Fern', exact: true }).tap();
  await p.getByText('Pinned.').waitFor();
  expect(st.posts.at(-1).path === '/notes/5/pin' && st.posts.at(-1).body.pinned === true, JSON.stringify(st.posts.at(-1)));
});

await step('staff add (v32): Use soon with an item and use-by saves with no note text', async () => {
  await p.getByRole('button', { name: 'Add a note' }).tap();
  await p.getByRole('button', { name: 'Use soon', exact: true }).tap();
  await p.getByText('Note (optional)').waitFor();
  await p.getByRole('button', { name: 'Tomorrow', exact: true }).tap();
  await p.fill('#nf-q', 'milk');
  await p.getByRole('button', { name: /Milk 2L \(synthetic\)/ }).tap();
  await shot(p, 'staff-10-use-soon-no-text');
  await p.getByRole('button', { name: 'Rach', exact: true }).tap();
  await p.getByText('Note added. Everyone sees it on Today.').waitFor();
  const b = st.posts.at(-1).body;
  expect(b.kind === 'use_soon' && b.body === '' && b.stock_item_id === 77 && b.use_by === '2026-12-06', JSON.stringify(b));
  expect(await p.locator('#notes .nbody', { hasText: 'Milk 2L (synthetic)' }).count() >= 1, 'item not shown as the main line');
  await shot(p, 'staff-11-today-no-text-note');
});
await step('race (5 Dec): Add a note before Today loads shows Loading names, then the names; what was typed is kept', async () => {
  st.holdMs = 2500;
  const q = await open(false);
  await q.getByRole('button', { name: 'Add a note' }).tap();
  await q.getByRole('button', { name: 'Heads-up', exact: true }).tap();
  await q.fill('#nf-body', 'Side gate sticks, lift it');
  await q.getByText('Loading names…').waitFor();
  await shot(q, 'staff-9-names-loading');
  await q.getByRole('button', { name: 'Fern', exact: true }).waitFor({ timeout: 8000 });
  expect(await q.inputValue('#nf-body') === 'Side gate sticks, lift it', 'typed text lost');
  st.holdMs = 0;
  await q.getByRole('button', { name: 'Fern', exact: true }).tap();
  await q.getByText('Note added. Everyone sees it on Today.').waitFor();
  expect(st.posts.at(-1).body.body === 'Side gate sticks, lift it' && st.posts.at(-1).body.by === 'Fern', JSON.stringify(st.posts.at(-1).body));
  await q.close();
});
const o = await open(true);
await step('owner Today: same notes; Josh can save as Josh', async () => {
  await o.getByText('Notes for next shift').waitFor();
  await o.locator('#note1 img.nthumb').waitFor();
  await o.getByRole('button', { name: 'Josh', exact: true }).waitFor();
  await shot(o, 'owner-1-today-notes');
  await o.getByRole('button', { name: 'Add a note' }).tap();
  expect(await o.locator('#app .grid button').first().innerText() === 'Josh', 'Josh not first name');
  await o.getByRole('button', { name: 'Cancel' }).tap();
});
await step('owner Josh tab: shift notes history (done and cleared, last 30 days), read-only', async () => {
  await o.getByRole('button', { name: 'Josh', exact: true }).tap();
  await o.getByRole('button', { name: /shift notes history/i }).waitFor();
  await shot(o, 'owner-2-josh-tab');
  await o.getByRole('button', { name: /shift notes history/i }).tap();
  await o.getByText(/Notes ticked off or cleared in the last 30 days/).waitFor();
  const t = await o.locator('#app').innerText();
  expect(t.includes('Cleared after its use-by date (Fri 4 Dec)') && t.includes('Cleared after 2 days') && t.includes('done by Fern, Wed 4:30pm'), t);
  expect(await o.getByRole('button', { name: /^(Done|Pin|Unpin)$/ }).count() === 0, 'history has buttons');
  await shot(o, 'owner-3-notes-history');
});
await step('no page or console errors', async () => expect(!errors.length, errors.join(' | ')));
await step('no request reached a production service (all answered locally)', async () => expect(!st.offPage.production.length, st.offPage.production.join(' | ')));
await browser.close();

for (const [s, n] of results) console.log(`${s}: ${n}`);
const failed = results.filter(r => r[0] !== 'pass').length;
console.log(`${results.length - failed} passed, ${failed} failed`);
console.log('stubbed non-app hosts:', [...new Set(st.offPage.other)].join(', ') || 'none');
process.exit(failed ? 1 : 0);
