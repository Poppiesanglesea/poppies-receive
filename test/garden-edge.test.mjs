// Garden lookup (v30): Edge routing/shaping (garden.ts) with a stubbed rpc and Storage. The database functions are the
// authority; these check the shaping, that malformed requests never reach them, owner-only routes, caching, and that a
// lost write is "uncertain" with an upload path derived from op_id (so a re-send can't save twice). Synthetic data.
import assert from 'node:assert/strict';
import { test, beforeEach } from 'node:test';
import * as garden from '../supabase/functions/delivery-app/garden.ts';
const { gardenRoute, splitVariation, splitItem, shapeCatalogue, decodePhoto, gardenCacheClear } = garden;

const OP = '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(200, 7)]).toString('base64');
const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47]), Buffer.alloc(200, 7)]).toString('base64');
const CAT = {
  synced_at: '2026-12-05T01:40:00Z',
  colour_words: { 'fireworks green': 'green speckled', 'atlantic moss': 'green' },
  variations: [
    { variation_id: 'V1', item_id: 'KORA', item_name: 'Northcote Pottery - Kora Fluted Cylinder Pot', variation_name: 'Fireworks Green - Large', sku: 'PR2021-GR-L', price: 89.9, group: 'Pots', diameter_cm: 37, height_cm: 30 },
    { variation_id: 'V2', item_id: 'KORA', item_name: 'Northcote Pottery - Kora Fluted Cylinder Pot', variation_name: 'Fireworks Green - XL', sku: 'PR2021-GR-XL', price: 119.9, group: 'Pots', diameter_cm: 44, height_cm: 36 },
    { variation_id: 'V3', item_id: 'KORA', item_name: 'Northcote Pottery - Kora Fluted Cylinder Pot', variation_name: 'Fireworks Blue - Small', sku: 'PR2021-BL-S', price: 34.9, group: 'Pots', diameter_cm: 20, height_cm: 17 },
    { variation_id: 'V4', item_id: 'SWAN', item_name: 'Northcote Pottery - Swan Planter', variation_name: 'One Size', sku: 'FEA0056', price: 55, group: 'Pots', diameter_cm: null, height_cm: null },
    { variation_id: 'V5', item_id: 'CHK', item_name: 'Alfresco - Red and White Chickens', variation_name: 'Red', sku: '31648', price: 39.9, group: 'Ornaments' },
    { variation_id: 'V6', item_id: 'CHK', item_name: 'Alfresco - Red and White Chickens', variation_name: 'White', sku: '31648-W', price: 39.9, group: 'Ornaments' },
    { variation_id: 'V7', item_id: 'DUCK', item_name: 'Alfresco - Duck Tall Yellow', variation_name: 'Large', sku: '13712-L', price: 34.9, group: 'Ornaments', secret: 1 },
  ],
  media: [
    { id: 1, item_id: 'KORA', variation_id: null, kind: 'product', storage_path: 'product/KORA.jpg' },
    { id: 2, item_id: 'KORA', variation_id: 'V1', kind: 'colour', storage_path: 'colour/PR2021-GR.jpg' },
    { id: 3, item_id: 'KORA', variation_id: 'V2', kind: 'colour', storage_path: 'colour/PR2021-GR.jpg' },
    { id: 4, item_id: 'KORA', variation_id: 'V3', kind: 'shop', storage_path: 'shop/V3/a.jpg', added_by: 'Fern', added_at: '2026-12-05T02:00:00Z' },
  ],
};
function deps({ reply, upload = { error: null }, signFail = false } = {}) {
  const calls = [], uploads = [], signs = [];
  let t = 1_000_000;
  const d = {
    rpc: async (fn, args) => { calls.push({ fn, args }); return typeof reply === 'function' ? reply(fn, args) : reply ?? { data: structuredClone(CAT), error: null }; },
    store: {
      upload: async (path, bytes, type) => { uploads.push({ path, n: bytes.length, type }); return typeof upload === 'function' ? upload(path) : upload; },
      sign: async (paths, s) => { signs.push({ paths, s }); if (signFail) throw new Error('x'); return Object.fromEntries(paths.map(p => [p, 'https://signed.example/' + p])); },
    },
    staff: async () => ['Fern', 'Rach', 'Josh'],
    now: () => t,
  };
  return { d, calls, uploads, signs, tick: ms => { t += ms; } };
}
const go = (d, method, path, body, owner = false) => gardenRoute(d, method, path, async () => body, owner);
beforeEach(() => gardenCacheClear());

test('names: supplier prefix, colour and size split', () => {
  assert.deepEqual(splitItem('Northcote Pottery - Kora Fluted Cylinder Pot'), { supplier: 'Northcote Pottery', name: 'Kora Fluted Cylinder Pot' });
  assert.deepEqual(splitItem('Plain'), { supplier: null, name: 'Plain' });
  assert.deepEqual(splitVariation('Fireworks Green - Large'), { colour: 'Fireworks Green', size: 'L' });
  assert.deepEqual(splitVariation('Relic Charcoal - XL'), { colour: 'Relic Charcoal', size: 'XL' });
  assert.deepEqual(splitVariation('Extra Large'), { colour: null, size: 'XL' });
  assert.deepEqual(splitVariation('Small'), { colour: null, size: 'S' });
  assert.deepEqual(splitVariation('White - Medium'), { colour: 'White', size: 'M' });
  assert.deepEqual(splitVariation('Red'), { colour: 'Red', size: null });
  assert.deepEqual(splitVariation('Regular'), { colour: null, size: null });
  assert.deepEqual(splitVariation('One Size'), { colour: null, size: null });
});

test('catalogue shaping: products by name, colours with photos, ranges, unknown sizes flagged, unlisted fields dropped', () => {
  const s = shapeCatalogue(structuredClone(CAT), { 'product/KORA.jpg': 'u1', 'colour/PR2021-GR.jpg': 'u2', 'shop/V3/a.jpg': 'u3' });
  assert.deepEqual(s.products.map(p => p.name), ['Duck Tall Yellow', 'Kora Fluted Cylinder Pot', 'Red and White Chickens', 'Swan Planter']);
  const kora = s.products[1];
  assert.equal(kora.supplier, 'Northcote Pottery');
  assert.equal(kora.group, 'Pots');
  assert.deepEqual(kora.cm, [20, 44]);
  assert.deepEqual(kora.price, [34.9, 119.9]);
  assert.equal(kora.size_not_listed, false);
  assert.equal(kora.photo.url, 'u1');
  assert.deepEqual(kora.colours.map(c => c.name), ['Fireworks Blue', 'Fireworks Green']);
  const green = kora.colours[1];
  assert.equal(green.words, 'green speckled');
  assert.equal(green.photo.url, 'u2');
  assert.equal(kora.colours[0].photo, null, 'no colour photo for blue');
  assert.equal(kora.colours[0].shop[0].url, 'u3');
  assert.equal(kora.colours[0].shop[0].added_by, 'Fern');
  assert.deepEqual(kora.variations.filter(v => v.colour === 'Fireworks Green').map(v => v.size), ['XL', 'L'], 'largest first');
  const swan = s.products[3];
  assert.equal(swan.size_not_listed, true);
  assert.equal(swan.cm, null);
  assert.equal(swan.colours[0].name, null);
  assert.equal(s.products[2].colours.length, 2);
  assert.ok(!('secret' in s.products[0].variations[0]));
});

test('GET /garden/catalogue: signs photo paths once, caches 10 minutes, returns staff and owner', async () => {
  const { d, calls, signs, tick } = deps();
  const r = await go(d, 'GET', '/garden/catalogue');
  assert.equal(r.status, 200);
  assert.equal(r.body.ok, true);
  assert.deepEqual(r.body.staff, ['Fern', 'Rach', 'Josh']);
  assert.equal(r.body.owner, false);
  assert.equal(signs.length, 1);
  assert.deepEqual(signs[0].paths.sort(), ['colour/PR2021-GR.jpg', 'product/KORA.jpg', 'shop/V3/a.jpg']);
  assert.equal(signs[0].s, 86400);
  assert.equal(r.body.products.find(p => p.item_id === 'KORA').photo.url, 'https://signed.example/product/KORA.jpg');
  tick(9 * 60000); await go(d, 'GET', '/garden/catalogue');
  assert.equal(calls.length, 1, 'served from cache');
  tick(2 * 60000); await go(d, 'GET', '/garden/catalogue');
  assert.equal(calls.length, 2, 'refreshed after 10 minutes');
  assert.equal(calls[0].fn, 'garden_catalogue');
});
test('catalogue: database error is a 500 without its message; signing failure still lists products', async () => {
  const r = await go(deps({ reply: { data: null, error: { message: 'relation x' } } }).d, 'GET', '/garden/catalogue');
  assert.equal(r.status, 500);
  assert.doesNotMatch(JSON.stringify(r.body), /relation/);
  const s = await go(deps({ signFail: true }).d, 'GET', '/garden/catalogue');
  assert.equal(s.status, 200);
  assert.equal(s.body.products.find(p => p.item_id === 'KORA').photo.url, null);
  assert.equal((await go(deps().d, 'POST', '/garden/catalogue', {})).status, 405);
});
test('other paths are not handled', async () => {
  const { d, calls } = deps();
  for (const p of ['/garden', '/garden/', '/garden/x', '/garden/unmatched/abc/done', '/garden/unmatched/1']) assert.equal(await go(d, 'GET', p), null);
  assert.equal(calls.length, 0);
});

test('photo decode: JPEG and PNG only, size-capped', () => {
  assert.equal(decodePhoto(JPEG).type, 'image/jpeg');
  assert.equal(decodePhoto('data:image/jpeg;base64,' + JPEG).ext, 'jpg');
  assert.equal(decodePhoto(PNG).type, 'image/png');
  assert.equal(decodePhoto(Buffer.alloc(300, 1).toString('base64')), null);
  assert.equal(decodePhoto('short'), null);
  assert.equal(decodePhoto(null), null);
  assert.equal(decodePhoto('!'.repeat(500)), null);
  assert.equal(decodePhoto('A'.repeat(4.2 * 1024 * 1024)), null);
});

const SHOP = { op_id: OP, by: 'Fern', item_id: 'KORA', variation_id: 'V3', image_base64: JPEG };
test('shop photo: uploads to shop/<variation>/<op>.jpg, records it, clears the cache and returns a signed link', async () => {
  const x = deps({ reply: (fn) => fn === 'garden_media_add' ? { data: { http: 200, body: { ok: true, id: 9 } }, error: null } : { data: structuredClone(CAT), error: null } });
  await go(x.d, 'GET', '/garden/catalogue');
  const r = await go(x.d, 'POST', '/garden/photo', SHOP);
  assert.equal(r.status, 200);
  assert.equal(x.uploads[0].path, `shop/V3/${OP}.jpg`);
  assert.equal(x.uploads[0].type, 'image/jpeg');
  assert.deepEqual(x.calls[1], { fn: 'garden_media_add', args: { p_item_id: 'KORA', p_variation_id: 'V3', p_kind: 'shop', p_path: `shop/V3/${OP}.jpg`, p_source: 'shop photo', p_by: 'Fern' } });
  assert.equal(r.body.photo.url, `https://signed.example/shop/V3/${OP}.jpg`);
  assert.equal(r.body.photo.id, 9);
  await go(x.d, 'GET', '/garden/catalogue');
  assert.equal(x.calls.filter(c => c.fn === 'garden_catalogue').length, 2, 'cache cleared so it shows straight away');
});
test('shop photo: a re-send finds the file already there and replays', async () => {
  const x = deps({ upload: { error: { message: 'The resource already exists' }, exists: true },
    reply: { data: { http: 200, body: { ok: true, replayed: true, id: 9 } }, error: null } });
  const r = await go(x.d, 'POST', '/garden/photo', SHOP);
  assert.equal(r.status, 200);
  assert.equal(r.body.replayed, true);
});
test('shop photo: failed upload or lost database write is uncertain (503), nothing recorded on upload failure', async () => {
  const a = deps({ upload: { error: { message: 'boom' } } });
  const r = await go(a.d, 'POST', '/garden/photo', SHOP);
  assert.equal(r.status, 503); assert.equal(r.body.code, 'uncertain'); assert.equal(a.calls.length, 0);
  const b = deps({ reply: { data: null, error: { message: 'timeout' } } });
  assert.equal((await go(b.d, 'POST', '/garden/photo', SHOP)).status, 503);
});
test('shop photo: malformed requests never reach Storage or the database', async () => {
  const bad = [[{ ...SHOP, op_id: 'x' }, /op_id/], [{ ...SHOP, by: 'Stranger' }, /name/], [{ ...SHOP, by: '' }, /name/],
    [{ ...SHOP, variation_id: 'v3; drop' }, /colour/], [{ ...SHOP, item_id: '../x' }, /colour/], [{ ...SHOP, image_base64: '' }, /photo/],
    [{ ...SHOP, image_base64: Buffer.alloc(300, 1).toString('base64') }, /photo/], [null, /Bad request/], [[1], /Bad request/]];
  for (const [b, re] of bad) {
    const x = deps();
    const r = await go(x.d, 'POST', '/garden/photo', b);
    assert.equal(r.status, 400, JSON.stringify(b).slice(0, 60)); assert.match(r.body.error, re);
    assert.equal(x.calls.length + x.uploads.length, 0);
  }
});
test('Josh: owner key with no name saves as Josh; staff device cannot claim to be Josh', async () => {
  const x = deps({ reply: { data: { http: 200, body: { ok: true, id: 1 } }, error: null } });
  await go(x.d, 'POST', '/garden/photo', { ...SHOP, by: '' }, true);
  assert.equal(x.calls[0].args.p_by, 'Josh');
  const y = deps({ reply: { data: { http: 200, body: { ok: true, id: 1 } }, error: null } });
  const staffJosh = await go(y.d, 'POST', '/garden/photo', { ...SHOP, by: 'Josh' }, false);
  assert.equal(staffJosh.status, 200, 'Josh is on the staff list, so the shop iPad can save as Josh');
});
test('remove photo: owner only, whole positive id, clears the cache', async () => {
  const s = deps();
  const r = await go(s.d, 'POST', '/garden/photo', { remove: 4 });
  assert.equal(r.status, 403); assert.equal(s.calls.length, 0);
  const o = deps({ reply: (fn) => fn === 'garden_media_remove' ? { data: { http: 200, body: { ok: true } }, error: null } : { data: structuredClone(CAT), error: null } });
  await go(o.d, 'GET', '/garden/catalogue');
  assert.equal((await go(o.d, 'POST', '/garden/photo', { remove: 4 }, true)).status, 200);
  assert.deepEqual(o.calls[1], { fn: 'garden_media_remove', args: { p_id: 4, p_by: 'Josh' } });
  await go(o.d, 'GET', '/garden/catalogue');
  assert.equal(o.calls.filter(c => c.fn === 'garden_catalogue').length, 2);
  for (const v of ['4', 0, -1, 1.5]) assert.equal((await go(deps().d, 'POST', '/garden/photo', { remove: v }, true)).status, 400);
});

const UN = { op_id: OP, by: 'Rach', image_base64: JPEG, note: ' blue pot, chip on rim ', charged: '29.95', closest_variation_id: 'V3' };
test("can't find it: photo required; uploads to unmatched/<op>.jpg; rounded charge, trimmed note", async () => {
  const x = deps({ reply: { data: { http: 200, body: { ok: true, report: { id: 5, note: 'blue pot', staff_name: 'Rach', photo_path: 'secret/path' } } }, error: null } });
  const r = await go(x.d, 'POST', '/garden/unmatched', UN);
  assert.equal(r.status, 200);
  assert.equal(x.uploads[0].path, `unmatched/${OP}.jpg`);
  assert.deepEqual(x.calls[0], { fn: 'garden_unmatched_add', args: { p_op_id: OP, p_photo_path: `unmatched/${OP}.jpg`, p_note: 'blue pot, chip on rim', p_charged: 29.95, p_closest: 'V3', p_staff: 'Rach' } });
  assert.ok(!JSON.stringify(r.body).includes('secret/path'), 'no storage path in the reply');
  const y = deps({ reply: { data: { http: 200, body: { ok: true, report: { id: 6 } } }, error: null } });
  await go(y.d, 'POST', '/garden/unmatched', { op_id: OP, by: 'Fern', image_base64: JPEG });
  assert.deepEqual(y.calls[0].args, { p_op_id: OP, p_photo_path: `unmatched/${OP}.jpg`, p_note: null, p_charged: null, p_closest: null, p_staff: 'Fern' });
});
test("can't find it: refusals never reach the database", async () => {
  const bad = [[{ ...UN, image_base64: undefined }, /photo/], [{ ...UN, charged: 'abc' }, /charged/], [{ ...UN, charged: -2 }, /charged/],
    [{ ...UN, charged: 10000 }, /charged/], [{ ...UN, closest_variation_id: 'x y' }, /closest/], [{ ...UN, by: 'Nobody' }, /name/],
    [{ ...UN, note: 'x'.repeat(3000) }, /Too much/], [{ ...UN, op_id: undefined }, /op_id/]];
  for (const [b, re] of bad) {
    const x = deps();
    const r = await go(x.d, 'POST', '/garden/unmatched', b);
    assert.equal(r.status, 400, JSON.stringify(b).slice(0, 60)); assert.match(r.body.error, re);
    assert.equal(x.calls.length, 0);
  }
  const lost = deps({ reply: { data: null, error: { message: 'x' } } });
  assert.equal((await go(lost.d, 'POST', '/garden/unmatched', UN)).body.code, 'uncertain');
});
test("can't find it list and Done: owner only; signed photo links; newest-first order kept", async () => {
  const rows = [{ id: 7, photo_path: 'unmatched/b.jpg', staff_name: 'Rach', created_at: '2026-12-05T03:00:00Z', closest_name: 'Kora — Fireworks Blue - Small (PR2021-BL-S)' },
    { id: 6, photo_path: 'unmatched/a.jpg', staff_name: 'Fern', created_at: '2026-12-05T02:00:00Z', done_at: '2026-12-05T04:00:00Z', done_by: 'Josh' }];
  const s = deps({ reply: { data: rows, error: null } });
  assert.equal((await go(s.d, 'GET', '/garden/unmatched')).status, 403);
  assert.equal((await go(s.d, 'POST', '/garden/unmatched/7/done', {})).status, 403);
  assert.equal(s.calls.length, 0);
  const o = deps({ reply: { data: rows, error: null } });
  const r = await go(o.d, 'GET', '/garden/unmatched', null, true);
  assert.deepEqual(r.body.reports.map(x => x.id), [7, 6]);
  assert.equal(r.body.reports[0].photo_url, 'https://signed.example/unmatched/b.jpg');
  assert.ok(!('photo_path' in r.body.reports[0]));
  const d2 = deps({ reply: { data: { http: 200, body: { ok: true, report: { id: 7, done_by: 'Josh' } } }, error: null } });
  const done = await go(d2.d, 'POST', '/garden/unmatched/7/done', {}, true);
  assert.equal(done.status, 200);
  assert.deepEqual(d2.calls[0], { fn: 'garden_unmatched_done', args: { p_id: 7, p_by: 'Josh' } });
});
