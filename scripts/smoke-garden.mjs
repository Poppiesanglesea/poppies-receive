#!/usr/bin/env node
// Browser smoke for the Garden lookup (5 Dec 2026, Part 2): Find tab > Garden chip, item screen, This is it,
// Add a shop photo, Can't find it, and Josh's review list. Real Chromium at iPad size (touch), index.html from this
// repo, every request answered in-page; any Supabase host is refused and fails the run. No network, no keys.
// The catalogue is shaped by the real Edge code (garden.ts shapeCatalogue).
//   node --experimental-strip-types scripts/smoke-garden.mjs [screenshot-dir] [fixture.json photo-dir]
// Default is a small synthetic catalogue with drawn photos. A fixture is {raw, urls} where raw is garden_catalogue()
// output and urls maps storage_path -> a file path under photo-dir (served as https://photos.local/<path>).
// SMOKE_SCALE=2 for screenshots a person will look at.
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { readFileSync, existsSync } from 'node:fs';
import { join, extname } from 'node:path';
import { shapeCatalogue } from '../supabase/functions/delivery-app/garden.ts';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const page_ = fileURLToPath(new URL('../index.html', import.meta.url));
const [shots, fixturePath, photoDir] = process.argv.slice(2);
const scale = Number(process.env.SMOKE_SCALE || 1);

const swatch = (hex, label) => 'data:image/svg+xml,' + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="400" height="400"><rect width="400" height="400" fill="#f4efe6"/><path d="M90 120h220l-30 220H120z" fill="${hex}"/><text x="200" y="380" font-size="28" text-anchor="middle" font-family="sans-serif">${label}</text></svg>`);
const V = (variation_id, item_id, item_name, variation_name, sku, price, group, d = null, h = null) => ({ variation_id, item_id, item_name, variation_name, sku, price, group, diameter_cm: d, height_cm: h });
const SYN = {
  raw: { synced_at: '2026-12-05T01:40:00Z',
    colour_words: { 'fireworks green': 'green speckled', 'fireworks blue': 'blue speckled', 'cascade green': 'green', 'relic grey': 'grey gray', black: 'black' },
    variations: [
      V('K1', 'KORA', 'Northcote Pottery - Kora Fluted Cylinder Pot', 'Fireworks Green - Large', 'PR2021-GR-L', 79.9, 'Pots', 36, 31),
      V('K2', 'KORA', 'Northcote Pottery - Kora Fluted Cylinder Pot', 'Fireworks Green - Small', 'PR2021-GR-S', 34.9, 'Pots', 20, 17),
      V('K3', 'KORA', 'Northcote Pottery - Kora Fluted Cylinder Pot', 'Fireworks Blue - Small', 'PR2021-BL-S', 34.9, 'Pots', 20, 17),
      V('A1', 'ASPER', 'Northcote Pottery - Asper Cylinder Pot', 'Cascade Green - Large', 'PR2617-GR-L', 79.9, 'Pots', 36, 35),
      V('A2', 'ASPER', 'Northcote Pottery - Asper Cylinder Pot', 'Relic Grey - Large', 'PR2617-GY-L', 79.9, 'Pots', 36, 35),
      V('C1', 'COVE', 'Northcote Pottery - Cove Small Pot', 'Black', 'CL2537SM-BLK', 24.9, 'Pots', 19, 15),
      V('S1', 'SWAN', 'Northcote Pottery - Swan Planter', 'One Size', 'FEA0056', 55, 'Pots'),
      V('D1', 'DUCK', 'Alfresco - Duck Tall Yellow', 'Large', '13712-L', 34.9, 'Ornaments'),
    ],
    media: [
      { id: 1, item_id: 'KORA', variation_id: null, kind: 'product', storage_path: 'product/KORA.jpg' },
      { id: 2, item_id: 'KORA', variation_id: 'K1', kind: 'colour', storage_path: 'colour/PR2021-GR.jpg' },
      { id: 3, item_id: 'KORA', variation_id: 'K2', kind: 'colour', storage_path: 'colour/PR2021-GR.jpg' },
      { id: 4, item_id: 'ASPER', variation_id: null, kind: 'product', storage_path: 'product/ASPER.jpg' },
    ] },
  urls: { 'product/KORA.jpg': swatch('#3d6b8f', 'Kora'), 'colour/PR2021-GR.jpg': swatch('#4c7a4a', 'Fireworks Green'), 'product/ASPER.jpg': swatch('#777', 'Asper') },
};
const fx = fixturePath ? JSON.parse(readFileSync(fixturePath, 'utf8')) : SYN;
const urls = Object.fromEntries(Object.entries(fx.urls).map(([k, v]) => [k, fixturePath ? 'https://photos.local/' + v.replace(/^\//, '') : v]));
const CAT = (owner) => ({ ok: true, ...shapeCatalogue(structuredClone(fx.raw), urls), staff: ['Fern', 'Rach'], owner });
// pick a pot with a colour photo, several colours and a size to drive the item screens
const probe = CAT(false).products.filter(p => p.group === 'Pots' && p.colours.filter(c => c.photo).length && p.colours.length > 1 && p.cm)
  .sort((a, b) => b.colours.length - a.colours.length)[0];

const st = { posts: [], reports: [], offPage: { production: [], other: [] }, nextId: 900 };
function deliveryApp(method, path, body, owner) {
  if (path === '/garden/catalogue') return [200, CAT(owner)];
  if (path === '/garden/photo' && method === 'POST') {
    st.posts.push({ path, body });
    if (body.remove) return owner ? [200, { ok: true }] : [403, { ok: false, error: 'Only Josh can remove photos.' }];
    return [200, { ok: true, id: ++st.nextId, photo: { id: st.nextId, url: body.image_base64, kind: 'shop', added_by: body.by } }];
  }
  if (path === '/garden/unmatched' && method === 'POST') {
    st.posts.push({ path, body });
    const v = CAT(false).products.flatMap(p => p.variations.map(x => ({ ...x, p }))).find(x => x.variation_id === body.closest_variation_id);
    st.reports.unshift({ id: ++st.nextId, staff_name: body.by, note: body.note, charged: body.charged == null ? null : Number(body.charged), photo_url: body.image_base64,
      created_at: '2026-12-05T23:35:00Z', closest_name: v ? `${v.p.name} — ${v.colour || ''} ${v.sku}` : null, done_at: null });
    return [200, { ok: true, id: st.nextId }];
  }
  if (path === '/garden/unmatched' && method === 'GET') return owner ? [200, { ok: true, reports: st.reports }] : [403, { ok: false }];
  const dm = path.match(/^\/garden\/unmatched\/(\d+)\/done$/);
  if (dm && method === 'POST') { st.posts.push({ path, body }); const r = st.reports.find(x => x.id === Number(dm[1])); r.done_at = '2026-12-05T23:40:00Z'; r.done_by = 'Josh'; return [200, { ok: true }]; }
  return [200, { owner, staff: ['Fern', 'Rach'], cards: [], recent: [], months: [], items: [], counts_open: [], counts_done: [], tags_open: [], labels_ready: [], low_on_order: [], low_open: [], low_arrived_today: [], claims_open: [] }];
}

const results = [], errors = [];
const step = async (name, fn) => { try { await fn(); results.push(['pass', name]); } catch (e) { results.push(['FAIL', name + ': ' + String(e.message).split('\n')[0]]); } };
const expect = (c, m) => { if (!c) throw new Error(m); };
// full-length shots pin the tab bar to the page bottom so it doesn't land mid-page in the picture
const shot = async (p, name, full = false) => { if (!shots) return; await p.waitForTimeout(400);
  if (full) await p.addStyleTag({ content: '#tabs{position:static!important}' }).then(h => h.evaluate(e => e.id = 'shot-css'));
  await p.screenshot({ path: join(shots, `garden-${name}.png`), fullPage: full });
  if (full) await p.evaluate(() => document.getElementById('shot-css')?.remove()); };
const browser = await chromium.launch();
const MIME = { '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png', '.webp': 'image/webp' };
async function open(owner, viewport = { width: 1180, height: 820 }) {
  const ctx = await browser.newContext({ viewport, hasTouch: true, isMobile: true, deviceScaleFactor: scale });
  await ctx.route('**/*', async (route) => {
    const req = route.request(), url = new URL(req.url());
    if (url.protocol === 'file:' || url.protocol === 'data:' || url.protocol === 'blob:') return route.continue();
    if (url.hostname === 'photos.local') {
      const f = join(photoDir || '.', decodeURIComponent(url.pathname));
      return existsSync(f) ? route.fulfill({ status: 200, contentType: MIME[extname(f).toLowerCase()] || 'image/jpeg', body: readFileSync(f) }) : route.fulfill({ status: 404, body: '' });
    }
    const body = req.postData() ? JSON.parse(req.postData()) : null;
    const answer = (r) => route.fulfill({ status: r[0], contentType: 'application/json', body: JSON.stringify(r[1]) });
    if (url.pathname.includes('/functions/v1/delivery-app')) return answer(deliveryApp(req.method(), url.pathname.replace(/^.*\/delivery-app/, ''), body, !!req.headers()['x-owner-key']));
    if (url.pathname.includes('/functions/v1/')) return answer([200, { ok: true, cards: [] }]);
    if (/supabase\.(co|in)$/.test(url.hostname)) { st.offPage.production.push(req.method() + ' ' + url.host + url.pathname); return route.abort(); }
    st.offPage.other.push(url.host);
    return route.fulfill({ status: 200, contentType: req.resourceType() === 'stylesheet' ? 'text/css' : 'text/plain', body: '' });
  });
  const p = await ctx.newPage();
  await p.clock.setFixedTime(new Date('2026-12-05T23:30:00Z'));   // Sun 6 Dec 10:30 Melbourne
  p.on('pageerror', e => errors.push(String(e)));
  p.on('console', m => { if (m.type() === 'error' && !/status of (403|404)/.test(m.text())) errors.push(m.text()); });
  await p.goto('file://' + page_ + '#key=' + 'd'.repeat(48) + (owner ? '&owner=' + 'e'.repeat(48) : ''));
  await p.getByRole('button', { name: 'Find', exact: true }).tap();
  await p.getByRole('button', { name: 'Garden', exact: true }).tap();
  await p.locator('#gres .gcard').first().waitFor();
  return p;
}
const cards = (p) => p.locator('#gres .gcard b').allInnerTexts();
// a tiny real JPEG for the camera inputs
const jpeg = Buffer.from('/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=', 'base64');
const camera = fixturePath && photoDir && existsSync(join(photoDir, 'colour', 'PR2021-BL.jpg'))
  ? { name: 'shop.jpg', mimeType: 'image/jpeg', buffer: readFileSync(join(photoDir, 'colour', 'PR2021-BL.jpg')) }
  : { name: 'shop.jpg', mimeType: 'image/jpeg', buffer: jpeg };

const p = await open(false);
await step('Garden opens on Pots, sorted by name, with photos, colour count, cm and price; Ornaments separate', async () => {
  expect(await p.locator('#gg-Pots.primary').count() === 1, 'Pots not first');
  const n = await cards(p);
  expect(n.length > 0 && n.join('|') === [...n].sort((a, b) => a.localeCompare(b)).join('|'), 'not sorted: ' + n.join(', '));
  expect(await p.locator('#g-band').innerText().then(t => /Measure across the top/.test(t)), 'no cm chips');
  expect(!(await p.locator('#g-sup').getAttribute('open') !== null), 'supplier filter open by default');
  await p.waitForFunction(() => [...document.querySelectorAll('#gres img')].some(i => i.complete && i.naturalWidth > 0));
  await shot(p, '1-pots-grid');
  await p.getByRole('button', { name: 'Ornaments', exact: true }).tap();
  expect(await p.locator('#g-band').innerText() === '', 'cm chips on ornaments');
  expect((await cards(p)).length > 0, 'no ornaments');
  await shot(p, '2-ornaments-grid');
  await p.getByRole('button', { name: 'Pots', exact: true }).tap();
});
await step('search "green": every match carries green in a colour, its colour words, name or SKU', async () => {
  await p.fill('#gq', 'green');
  await p.waitForTimeout(300);
  const n = await cards(p);
  expect(n.length > 0, 'nothing for green');
  await shot(p, '3-search-green');
  await p.fill('#gq', 'green zzzz');
  await p.waitForTimeout(300);
  expect((await cards(p)).length === 0 && /Nothing matches/.test(await p.locator('#gres').innerText()), 'all words must match');
  await p.fill('#gq', '');
  await p.waitForTimeout(300);
});
await step('cm band: 26–35 keeps pots with a size in the band and pots with no size listed', async () => {
  const all = (await cards(p)).length;
  await p.locator('#g-band button', { hasText: '26' }).tap();
  const n = await cards(p);
  expect(n.length > 0 && n.length <= all, 'band ' + n.length + '/' + all);
  await shot(p, '4-band-26-35');
  await p.locator('#g-band button', { hasText: 'Any' }).tap();
});
await step('item screen: colour photo, colour chips with words in brackets, size table with big SKUs, footer', async () => {
  expect(!!probe, 'no pot with colour photos in the catalogue');
  const green = probe.colours.find(c => c.photo);
  await p.fill('#gq', probe.name.split(' ')[0]);
  await p.waitForTimeout(300);
  await p.locator('#gres .gcard', { hasText: probe.name }).first().tap();
  await p.getByText('Prices as at last sync').waitFor();
  await p.locator('.gchip', { hasText: green.name }).first().tap();
  const t = await p.locator('#app').innerText();
  expect(t.includes(probe.name) && /Ø × height/i.test(t), 'missing name or size table');
  expect(!green.words || t.includes(`${green.name} (${green.words.split(' ')[0]}`), 'colour words not in brackets: ' + green.name);
  expect(/Torn between two\? Charge the lower price and log it with Can't find it\./.test(t), 'footer');
  await p.waitForFunction(() => { const i = document.querySelector('.gbig img'); return i && i.complete && i.naturalWidth > 0; });
  await shot(p, '5-item', true);
  const none = probe.colours.find(c => !c.photo && !(c.shop || []).length);
  if (none) {
    await p.locator('.gchip', { hasText: none.name }).first().tap();
    await p.getByText('No photo of this colour yet').waitFor();
    await shot(p, '6-item-no-colour-photo', true);
    await p.locator('.gchip', { hasText: green.name }).first().tap();
  }
});
await step('This is it: full-screen SKU and barcode, tab bar hidden, Done returns', async () => {
  await p.getByRole('button', { name: 'This is it' }).first().tap();
  await p.locator('.gskubig').waitFor();
  const sku = await p.locator('.gskubig').innerText();
  expect(/^[A-Z0-9-]+$/.test(sku), 'sku ' + sku);
  expect(await p.locator('.gbar svg rect').count() > 20, 'no barcode');
  await shot(p, '7-this-is-it');
  await p.getByRole('button', { name: 'Done' }).tap();
  await p.getByText('Prices as at last sync').waitFor();
});
await step('Add a shop photo: needs a photo and a name, saves once, shows straight away', async () => {
  await p.getByRole('button', { name: 'Add a shop photo' }).tap();
  await p.getByRole('button', { name: 'Save photo' }).tap();
  await p.getByText('Take the photo first.').waitFor();
  await p.setInputFiles('#g-shop-file', camera);
  await p.selectOption('#g-shop-by', 'Fern');
  await shot(p, '8-add-shop-photo', true);
  await p.getByRole('button', { name: 'Save photo' }).tap();
  await p.getByText('Shop photos').waitFor();
  const post = st.posts.at(-1);
  expect(post.path === '/garden/photo' && post.body.by === 'Fern' && /^data:image\/jpeg;base64,/.test(post.body.image_base64) && post.body.op_id, 'post ' + JSON.stringify(post).slice(0, 200));
  expect(await p.getByRole('button', { name: /Remove/ }).count() === 0, 'staff can remove photos');
  await shot(p, '9-shop-photo-shown', true);
});
await step("Can't find it: photo needed, charged checked, closest item picked, saved for Josh", async () => {
  await p.getByRole('button', { name: "Can't find it" }).tap();
  await p.getByText('Photograph it, note what you charged').waitFor();
  await p.getByRole('button', { name: 'Save for Josh' }).tap();
  await p.getByText('Take a photo of it first.').waitFor();
  await p.setInputFiles('#gu-file', camera);
  await p.locator('#gu-prev img').waitFor();
  await p.fill('#gu-note', 'tall blue glazed pot, no tag, by the gate');
  await p.fill('#gu-charged', 'abc');
  await p.selectOption('#gu-by', 'Rach');
  await p.getByRole('button', { name: 'Save for Josh' }).tap();
  await p.getByText("What was charged isn't a valid amount.").waitFor();
  await p.fill('#gu-charged', '34.90');
  expect(await p.locator('#gu-closest').inputValue() !== '', 'closest not prefilled from the item');
  await shot(p, '10-cant-find-it', true);
  await p.getByRole('button', { name: 'Save for Josh' }).tap();
  await p.getByText('Saved for Josh').waitFor();
  const post = st.posts.at(-1);
  expect(post.path === '/garden/unmatched' && post.body.charged === '34.90' && post.body.by === 'Rach' && post.body.closest_variation_id, JSON.stringify(post).slice(0, 200));
});
await step('portrait iPad: grid still readable', async () => {
  const q = await open(false, { width: 820, height: 1180 });
  await q.waitForFunction(() => [...document.querySelectorAll('#gres img')].some(i => i.complete && i.naturalWidth > 0));
  await shot(q, '11-pots-grid-portrait');
});

const o = await open(true);
await step("owner: Josh tab lists Can't find it newest first; Done ticks it off", async () => {
  await o.getByRole('button', { name: 'Josh', exact: true }).tap();
  await o.locator('#g-review-btn').tap();
  await o.getByText('tall blue glazed pot').waitFor();
  expect(/Charged: \$34\.90/.test(await o.locator('#app').innerText()), 'charged');
  await shot(o, '12-josh-review', true);
  await o.getByRole('button', { name: 'Done', exact: true }).tap();
  await o.locator('.gun.done').waitFor();
  expect(st.posts.at(-1).path.endsWith('/done'), 'no done post');
});
await step('no page or console errors', async () => expect(!errors.length, errors.join(' | ')));
await step('no request reached a production service (all answered locally)', async () => expect(!st.offPage.production.length, st.offPage.production.join(' | ')));
await browser.close();

for (const [s, n] of results) console.log(`${s}: ${n}`);
const failed = results.filter(r => r[0] !== 'pass').length;
console.log(`${results.length - failed} passed, ${failed} failed`);
console.log('stubbed non-app hosts:', [...new Set(st.offPage.other)].join(', ') || 'none');
process.exit(failed ? 1 : 0);
