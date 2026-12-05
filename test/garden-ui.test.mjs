// Garden lookup page (5 Dec 2026, Part 2): Find tab > Garden chip. Synthetic catalogue shaped by the real Edge code
// (garden.ts shapeCatalogue), page run in a vm with a stubbed fetch. No network.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';
import { shapeCatalogue } from '../supabase/functions/delivery-app/garden.ts';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const V = (variation_id, item_id, item_name, variation_name, sku, price, group, d = null, h = null) => ({ variation_id, item_id, item_name, variation_name, sku, price, group, diameter_cm: d, height_cm: h });
const RAW = {
  synced_at: '2026-12-05T01:40:00Z',
  colour_words: { 'fireworks green': 'green speckled', 'fireworks blue': 'blue speckled', 'cascade green': 'green', 'atlantic moss': 'green', 'relic grey': 'grey gray', 'black': 'black' },
  variations: [
    V('K1', 'KORA', 'Northcote Pottery - Kora Fluted Cylinder Pot', 'Fireworks Green - XL', 'PR2021-GR-XL', 119.9, 'Pots', 44, 36),
    V('K2', 'KORA', 'Northcote Pottery - Kora Fluted Cylinder Pot', 'Fireworks Green - Small', 'PR2021-GR-S', 34.9, 'Pots', 20, 17),
    V('K3', 'KORA', 'Northcote Pottery - Kora Fluted Cylinder Pot', 'Fireworks Blue - Small', 'PR2021-BL-S', 34.9, 'Pots', 20, 17),
    V('A1', 'ASPER', 'Northcote Pottery - Asper Cylinder Pot', 'Cascade Green - Large', 'PR2617-GR-L', 79.9, 'Pots', 36, 35),
    V('A2', 'ASPER', 'Northcote Pottery - Asper Cylinder Pot', 'Relic Grey - Large', 'PR2617-GY-L', 79.9, 'Pots', 36, 35),
    V('M1', 'MONT', 'Northcote Pottery - Montague Egg Pot', 'Atlantic Moss - Small', 'MS12044-ATMG-S', 49.9, 'Pots', 26, 26),
    V('C1', 'COVE', 'Northcote Pottery - Cove Small Pot', 'Black', 'CL2537SM-BLK', 24.9, 'Pots', 19, 15),
    V('S1', 'SWAN', 'Northcote Pottery - Swan Planter', 'One Size', 'FEA0056', 55, 'Pots'),
    V('Z1', 'ZINC', 'Alfresco - Flower Zinc Pot', 'Small', '29034-S', 17.95, 'Pots', 18, 20),
    V('D1', 'DUCK', 'Alfresco - Duck Tall Yellow', 'Large', '13712-L', 34.9, 'Ornaments'),
  ],
  media: [
    { id: 1, item_id: 'KORA', variation_id: null, kind: 'product', storage_path: 'product/KORA.jpg' },
    { id: 2, item_id: 'KORA', variation_id: 'K1', kind: 'colour', storage_path: 'colour/PR2021-GR.jpg' },
    { id: 5, item_id: 'KORA', variation_id: 'K3', kind: 'shop', storage_path: 'shop/K3/x.jpg', added_by: 'Fern' },
  ],
};
const urls = { 'product/KORA.jpg': 'https://signed/kora', 'colour/PR2021-GR.jpg': 'https://signed/green', 'shop/K3/x.jpg': 'https://signed/shop' };
const CAT = (owner = false) => ({ ok: true, ...shapeCatalogue(structuredClone(RAW), urls), staff: ['Fern', 'Rach', 'Josh'], owner });

function page({ owner = false, routes = {}, store = {}, failCatalogue = false } = {}) {
  const elements = new Map(), calls = [];
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', className: '', disabled: false, files: null, setAttribute() {} }); return elements.get(id); };
  const ls = { pd_key: 'd'.repeat(48), pd_find: 'garden', ...(owner ? { pd_owner: 'e'.repeat(48) } : {}), ...store };
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k in ls ? ls[k] : null), setItem: (k, v) => { ls[k] = String(v); } },
    window: { scrollTo() {} }, navigator: {}, confirm: () => true,
    document: { getElementById: el, querySelector: () => null, querySelectorAll: () => [], addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: (f) => { f(); return 1; }, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise,
    crypto: { randomUUID: () => '6f1d2c3b-4a59-4e6f-8a7b-' + String(calls.length).padStart(12, '0') },
    fetch: async (url, opts = {}) => {
      const path = url.replace(/^https:\/\/[^/]+\/functions\/v1\/[^/]+/, '');
      const body = opts.body ? JSON.parse(opts.body) : null;
      calls.push({ path, method: opts.method || 'GET', body });
      let [status, json] = path === '/garden/catalogue' ? (failCatalogue ? [0, null] : [200, CAT(owner)]) : [200, {}];
      if (routes[path]) [status, json] = await routes[path](body, calls);
      if (status === 0) throw new Error('offline');
      return { ok: status >= 200 && status < 300, status, json: async () => json };
    },
  });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  return { run, el, calls, ls, app: () => el('app').innerHTML, grid: () => el('gres').innerHTML };
}
const tick = async (n = 6) => { for (let i = 0; i < n; i++) await new Promise(r => setImmediate(r)); };
async function garden(opts) { const a = page(opts); await tick(); await a.run('goTab("find")'); await tick(); return a; }
const names = (h) => [...h.matchAll(/<b>([^<]+)<\/b>/g)].map(m => m[1]);

test('Garden chip: Pots first, sorted by name, photo, colour count, cm range and price range; Ornaments separate', async () => {
  const a = await garden();
  const h = a.app();
  assert.match(h, /id="gg-Pots" class="primary small"[\s\S]*id="gg-Ornaments" class="secondary small"/);
  assert.deepEqual(names(a.grid()), ['Asper Cylinder Pot', 'Cove Small Pot', 'Flower Zinc Pot', 'Kora Fluted Cylinder Pot', 'Montague Egg Pot', 'Swan Planter']);
  assert.match(a.grid(), /data-src="https:\/\/signed\/kora"/);
  assert.match(a.grid(), /Kora Fluted Cylinder Pot<\/b><span class="muted">2 colours · 20–44 cm<\/span>\s*<span class="gprice">\$34\.90–\$119\.90/);
  assert.match(a.grid(), /Swan Planter<\/b><span class="muted"><span class="pill warn">size not listed<\/span>/);
  assert.match(a.el('g-band').innerHTML, /Measure across the top/);
  assert.match(h, /<details id="g-sup" class="gsup" ontoggle/, 'supplier filter collapsed by default');
  await a.run('gGroup("Ornaments")'); await tick();
  assert.deepEqual(names(a.grid()), ['Duck Tall Yellow']);
  assert.doesNotMatch(a.el('g-band').innerHTML, /Measure across/, 'no cm chips for ornaments');
});

test('search: every word must match; "green" finds Fireworks Green, Cascade Green and Atlantic Moss through colour words', async () => {
  const a = await garden();
  const q = (s) => { a.run(`GD.q=${JSON.stringify(s)};gGrid()`); return names(a.grid()); };
  assert.deepEqual(q('green'), ['Asper Cylinder Pot', 'Kora Fluted Cylinder Pot', 'Montague Egg Pot']);
  assert.deepEqual(q('green fluted'), ['Kora Fluted Cylinder Pot']);
  assert.deepEqual(q('speckled'), ['Kora Fluted Cylinder Pot'], 'pattern word from colour words');
  assert.deepEqual(q('PR2617'), ['Asper Cylinder Pot'], 'SKU fragment');
  assert.deepEqual(q('ms12044atmg'), ['Montague Egg Pot'], 'SKU without dashes');
  assert.deepEqual(q('gray'), ['Asper Cylinder Pot']);
  assert.deepEqual(q('green zinc'), []);
  assert.match(a.grid(), /Nothing matches/);
});

test('size chips: a product shows if any size is in the band; no-cm products always show', async () => {
  const a = await garden();
  const band = (b) => { a.run(`gBand(${JSON.stringify(b)})`); return names(a.grid()); };
  assert.match(a.el('g-band').innerHTML, /Any[\s\S]*under 16[\s\S]*16–20[\s\S]*21–25[\s\S]*26–35[\s\S]*36\+ cm/);
  assert.deepEqual(band('u16'), ['Swan Planter']);
  assert.deepEqual(band('16'), ['Cove Small Pot', 'Flower Zinc Pot', 'Kora Fluted Cylinder Pot', 'Swan Planter']);
  assert.deepEqual(band('26'), ['Montague Egg Pot', 'Swan Planter']);
  assert.deepEqual(band('36'), ['Asper Cylinder Pot', 'Kora Fluted Cylinder Pot', 'Swan Planter']);
  assert.deepEqual(band('any').length, 6);
});

test('supplier filter narrows the grid', async () => {
  const a = await garden();
  await a.run('gSup("Alfresco")'); await tick();
  assert.deepEqual(names(a.grid()), ['Flower Zinc Pot']);
  assert.match(a.app(), /<summary>Supplier: Alfresco<\/summary>/);
});

test('item screen: opens on the searched colour; colour chips with words in brackets; size table with cm, price, big SKU; footer', async () => {
  const a = await garden();
  a.run('GD.q="green"');
  await a.run('gardenItem("KORA")');
  const h = a.app();
  assert.match(h, /<h2>Kora Fluted Cylinder Pot<\/h2>/);
  assert.match(h, /class="gbig"><img[^>]*data-src="https:\/\/signed\/green"/, 'large photo of the selected colour');
  assert.match(h, /gchip on[^>]*>[\s\S]*?<span>Fireworks Green \(green speckled\)<\/span>/);
  assert.match(h, /<span>Fireworks Blue \(blue speckled\)<\/span>/);
  assert.match(h, /<td>XL<\/td><td>44 × 36<\/td>\s*<td><b>\$119\.90<\/b><\/td><td class="gsku">PR2021-GR-XL<\/td>/);
  assert.ok(h.indexOf('PR2021-GR-XL') < h.indexOf('PR2021-GR-S'), 'largest first');
  assert.doesNotMatch(h, /PR2021-BL-S<\/td>/, 'only the selected colour');
  assert.match(h, /Prices as at last sync \([^)]+\)\. Torn between two\? Charge the lower price and log it with Can't find it\./);
  assert.match(h, /Add a shop photo/);
});
test('item screen: a colour with no colour photo shows its shop photo, else the product photo and says so', async () => {
  const a = await garden();
  await a.run('gardenItem("KORA", "Fireworks Blue")');
  assert.match(a.app(), /class="gbig"><img[^>]*data-src="https:\/\/signed\/shop"/);
  assert.match(a.app(), /Shop photos[\s\S]*Fern/);
  assert.doesNotMatch(a.app(), /onclick="gRemove/, 'staff cannot remove');
  a.run('gProduct("KORA").colours.find(c => c.name === "Fireworks Blue").shop = []');
  await a.run('gardenItem("KORA", "Fireworks Blue")');
  assert.match(a.app(), /class="gbig"><img[^>]*data-src="https:\/\/signed\/kora"[\s\S]*No photo of this colour yet — showing the product photo\./);
  await a.run('gardenItem("SWAN")');
  assert.match(a.app(), /No photo of this colour yet\./);
  assert.match(a.app(), /<td>One size<\/td><td><span class="muted">size not listed<\/span><\/td>/);
});

test('This is it: full-screen SKU card with a scannable Code 128 barcode, tab bar hidden', async () => {
  const a = await garden();
  await a.run('gThisIs("KORA", "K1")');
  const h = a.app();
  assert.match(h, /<div class="gskubig">PR2021-GR-XL<\/div>/);
  assert.match(h, /<svg[^>]*aria-label="Barcode PR2021-GR-XL"/);
  assert.match(h, /\$119\.90/);
  assert.equal(a.el('tabs').className, 'hidden');
  // every Code 128 pattern is 11 modules (stop 13), and the checksum is the standard one
  const table = a.run('C128');
  assert.equal(table.length, 107);
  table.forEach((p, i) => assert.equal([...p].reduce((s, d) => s + Number(d), 0), i === 106 ? 13 : 11, `pattern ${i}`));
  const svg = a.run('code128Svg("PJJ123C")');
  const widths = [...svg.matchAll(/width="(\d+)" height="90"\/>/g)].length;
  assert.ok(widths > 20);
  assert.equal(a.run('code128Svg("ü")'), '', 'non-ASCII SKU: no barcode, SKU still shown');
  await a.run('gardenItem("KORA", "Fireworks Green")');
  assert.equal(a.el('tabs').className, '');
});

test('Add a shop photo: needs photo and name; posts the colour variation with op_id; shows straight away; re-send keeps op_id', async () => {
  let n = 0;
  const a = await garden({ routes: { '/garden/photo': async (b) => (++n === 1 ? [503, { ok: false, code: 'uncertain', error: 'Not sure it saved.' }]
    : [200, { ok: true, id: 77, photo: { id: 77, url: 'https://signed/new', added_by: b.by } }]) } });
  a.run('shrink = async () => "data:image/jpeg;base64,AAAA"');
  await a.run('gardenItem("KORA", "Fireworks Blue")');
  await a.run('gShopPhoto("KORA", "K3")');
  assert.match(a.el('g-shop').innerHTML, /capture="environment"/);
  await a.run('gShopSave("KORA", "K3")');
  assert.match(a.el('g-shop-msg').innerHTML, /Take the photo first/);
  a.el('g-shop-file').files = [{}];
  await a.run('gShopSave("KORA", "K3")');
  assert.match(a.el('g-shop-msg').innerHTML, /Pick your name first/);
  a.el('g-shop-by').value = 'Rach';
  await a.run('gShopSave("KORA", "K3")'); await tick();
  assert.match(a.el('g-shop-msg').innerHTML, /won't be saved twice/);
  await a.run('gShopSave("KORA", "K3")'); await tick();
  const posts = a.calls.filter(c => c.path === '/garden/photo');
  assert.equal(posts.length, 2);
  assert.equal(posts[0].body.op_id, posts[1].body.op_id, 'same op_id on re-send');
  assert.deepEqual({ ...posts[1].body, op_id: 'x' }, { op_id: 'x', by: 'Rach', item_id: 'KORA', variation_id: 'K3', image_base64: 'data:image/jpeg;base64,AAAA' });
  assert.match(a.app(), /class="gbig"><img[^>]*data-src="https:\/\/signed\/new"/, 'new shop photo shows straight away');
});

test('Josh can remove a shop photo', async () => {
  const a = await garden({ owner: true, routes: { '/garden/photo': async () => [200, { ok: true }] } });
  await a.run('gardenItem("KORA", "Fireworks Blue")');
  assert.match(a.app(), /onclick="gRemove\(5, &quot;KORA&quot;, &quot;Fireworks Blue&quot;\)"/);
  await a.run('gRemove(5, "KORA", "Fireworks Blue")'); await tick();
  assert.deepEqual(a.calls.filter(c => c.path === '/garden/photo')[0].body, { remove: 5 });
  assert.doesNotMatch(a.app(), /Shop photos/);
});

test("Can't find it: photo required; note, charged, closest (prefilled from the item) and name posted once per op", async () => {
  const a = await garden({ routes: { '/garden/unmatched': async () => [200, { ok: true, report: { id: 3 } }] } });
  a.run('shrink = async () => "data:image/jpeg;base64,BBBB"');
  await a.run('gardenUnmatched("K3")');
  assert.match(a.app(), /<option value="K3" selected>Kora Fluted Cylinder Pot — Fireworks Blue Small \(PR2021-BL-S\)<\/option>/);
  a.el('gu-by').value = 'Fern';
  await a.run('gUnSave()');
  assert.match(a.el('gu-msg').innerHTML, /Take a photo of it first/);
  await a.run('gUnPhoto({ files: [{}] })');
  a.el('gu-charged').value = 'abc';
  await a.run('gUnSave()');
  assert.match(a.el('gu-msg').innerHTML, /isn't a valid amount/);
  Object.assign(a.el('gu-charged'), { value: '$34.90' }); a.el('gu-note').value = 'blue, no tag'; a.el('gu-closest').value = 'K3';
  await a.run('gUnSave()'); await tick();
  const p = a.calls.filter(c => c.path === '/garden/unmatched');
  assert.equal(p.length, 1);
  assert.equal(p[0].body.image_base64, 'data:image/jpeg;base64,BBBB');
  assert.deepEqual({ note: p[0].body.note, charged: p[0].body.charged, closest: p[0].body.closest_variation_id, by: p[0].body.by }, { note: 'blue, no tag', charged: '34.90', closest: 'K3', by: 'Fern' });
  assert.match(a.app(), /Saved for Josh/);
});

test("Josh tab: Can't find it button with open count; review list newest first with Done tick", async () => {
  let reports = [{ id: 2, staff_name: 'Rach', created_at: '2026-12-05T03:00:00Z', note: 'green egg pot', charged: 49.9, closest_name: 'Montague', photo_url: 'https://signed/u2' },
    { id: 1, staff_name: 'Fern', created_at: '2026-12-05T02:00:00Z', done_at: '2026-12-05T04:00:00Z', done_by: 'Josh' }];
  const a = await garden({ owner: true, routes: {
    '/deliveries': async () => [200, { owner: true, staff: [], cards: [] }],
    '/garden/unmatched': async () => [200, { ok: true, reports }],
    '/garden/unmatched/2/done': async () => { reports = reports.map(r => r.id === 2 ? { ...r, done_at: 'x', done_by: 'Josh' } : r); return [200, { ok: true }]; } } });
  await a.run('goTab("josh")'); await tick();
  assert.match(a.el('own-needs').innerHTML, /id="g-review-btn"/);
  assert.equal(a.el('g-review-btn').textContent, "garden: can't find it (1)");
  await a.run('gardenReview()'); await tick();
  const h = a.app();
  assert.ok(h.indexOf('Rach') < h.indexOf('Fern'), 'newest first');
  assert.match(h, /green egg pot[\s\S]*Charged: \$49\.90 · Closest: Montague[\s\S]*onclick="gReviewDone\(2\)">Done/);
  assert.match(h, /<span class="pill">Done · Josh<\/span>/);
  await a.run('gReviewDone(2)'); await tick();
  assert.ok(a.calls.some(c => c.path === '/garden/unmatched/2/done' && c.method === 'POST'));
  assert.doesNotMatch(a.app(), /gReviewDone\(2\)/);
});

test('weak signal: the last saved Garden list is shown with a note; nothing saved yet shows a retry', async () => {
  const first = await garden();
  const saved = first.ls.pd_garden;
  assert.ok(saved && JSON.parse(saved).cat.products.length === 7);
  const b = await garden({ failCatalogue: true, store: { pd_garden: saved } });
  assert.match(b.app(), /Weak signal — showing the list saved/);
  assert.equal(names(b.grid()).length, 6);
  const c = await garden({ failCatalogue: true });
  assert.match(c.app(), /Couldn't load the Garden list[\s\S]*Try again/);
});
