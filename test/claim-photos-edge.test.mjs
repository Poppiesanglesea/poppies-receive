// Claim photos (v34, 5 Dec 2026): pilots.ts uploads an optional report photo to claims/<op_id>.jpg in the private bucket
// claim-photos before claim_report, and replies carry signed links, never the path. Stubbed rpc and storage.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { pilotRoute, CLAIMS_BUCKET } from '../supabase/functions/delivery-app/pilots.ts';

const OP = '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b';
const PATH = `claims/${OP}.jpg`;
const JPEG = 'data:image/jpeg;base64,' + Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 4]).toString('base64');
const PNG = 'data:image/png;base64,' + Buffer.from([0x89, 0x50, 0x4e, 0x47]).toString('base64');
const staff = async () => ['Fern'];
const REPORT = { op_id: OP, by: 'Fern', source_id: 'S1', line_no: 2, kind: 'damaged', qty_received: 3, qty_affected: 1, note: 'cracked' };
const CLAIM = { id: 4, source_id: 'S1', line_no: 2, description: 'Eggs', kind: 'damaged', qty_received: 3, qty_affected: 1,
  status: 'reported', events: [], photo_path: PATH, unit_price_ex_gst: 9 };
function stubs({ reply = { data: { http: 200, body: { ok: true, claim: CLAIM } }, error: null }, upload = { error: null } } = {}) {
  const calls = [], ups = [], signs = [];
  const rpc = async (fn, args) => { calls.push({ fn, args }); return typeof reply === 'function' ? reply(fn, args) : reply; };
  const store = {
    upload: async (p, b) => { ups.push({ p, n: b.length }); if (upload === 'throw') throw new Error('net'); return upload; },
    sign: async (paths) => { signs.push(paths); return Object.fromEntries(paths.map(p => [p, 'https://signed.example/' + p + '?t=1'])); },
  };
  return { rpc, store, calls, ups, signs };
}
const post = (s, body, owner = false) => pilotRoute(s.rpc, 'POST', '/claims', async () => body, staff, owner, s.store);

test('bucket is the private claim-photos bucket', () => assert.equal(CLAIMS_BUCKET, 'claim-photos'));

test('report with photo: uploads to claims/<op_id>.jpg first, passes the path, reply has a signed link and no path', async () => {
  const s = stubs();
  const r = await post(s, { ...REPORT, photo: JPEG });
  assert.equal(r.status, 200);
  assert.deepEqual(s.ups, [{ p: PATH, n: 8 }]);
  assert.equal(s.calls[0].args.p_photo_path, PATH);
  assert.equal(r.body.claim.photo_url, 'https://signed.example/' + PATH + '?t=1');
  assert.equal(r.body.claim.has_photo, true);
  assert.ok(!('photo_path' in r.body.claim));
  assert.ok(!('unit_price_ex_gst' in r.body.claim), 'staff reply still has no cost');
});

test('report without photo: no upload, no p_photo_path (same call as before v34)', async () => {
  const s = stubs({ reply: { data: { http: 200, body: { ok: true, claim: { ...CLAIM, photo_path: null } } }, error: null } });
  const r = await post(s, REPORT);
  assert.equal(r.status, 200);
  assert.equal(s.ups.length, 0);
  assert.ok(!('p_photo_path' in s.calls[0].args));
  assert.equal(r.body.claim.has_photo, false);
  assert.equal(r.body.claim.photo_url, null);
});

test('a photo does not count toward the 4000-character text limit; a non-JPEG is refused before anything happens', async () => {
  const s = stubs();
  const big = 'data:image/jpeg;base64,' + Buffer.concat([Buffer.from([0xff, 0xd8, 0xff]), Buffer.alloc(300000, 7)]).toString('base64');
  assert.equal((await post(s, { ...REPORT, photo: big })).status, 200);
  const t = stubs();
  const r = await post(t, { ...REPORT, photo: PNG });
  assert.equal(r.status, 400);
  assert.match(r.body.error, /photo couldn't be read/);
  assert.equal(t.ups.length + t.calls.length, 0);
});

test('failed upload: 503 photo_failed, the claim is not reported; an already-there photo (retry) goes ahead', async () => {
  const s = stubs({ upload: { error: { message: 'boom' } } });
  const r = await post(s, { ...REPORT, photo: JPEG });
  assert.equal(r.status, 503);
  assert.equal(r.body.code, 'photo_failed');
  assert.equal(s.calls.length, 0);
  const t = stubs({ upload: 'throw' });
  assert.equal((await post(t, { ...REPORT, photo: JPEG })).body.code, 'photo_failed');
  const u = stubs({ upload: { error: { message: 'The resource already exists' }, exists: true } });
  assert.equal((await post(u, { ...REPORT, photo: JPEG })).status, 200);
  assert.equal(u.calls[0].args.p_photo_path, PATH);
});

test('GET /claims signs each photo once; a path outside claims/ is never signed; signing failure only hides photos', async () => {
  const s = stubs({ reply: { data: { pilot: { open: true }, claims: [CLAIM, { ...CLAIM, id: 5 }, { ...CLAIM, id: 6, photo_path: 'notes/x.jpg' }] }, error: null } });
  const r = await pilotRoute(s.rpc, 'GET', '/claims', async () => null, staff, true, s.store);
  assert.deepEqual(s.signs, [[PATH]]);
  assert.deepEqual(r.body.claims.map(c => [c.has_photo, !!c.photo_url]), [[true, true], [true, true], [false, false]]);
  const bad = stubs({ reply: { data: { claims: [CLAIM] }, error: null } });
  bad.store.sign = async () => { throw new Error('x'); };
  const r2 = await pilotRoute(bad.rpc, 'GET', '/claims', async () => null, staff, true, bad.store);
  assert.equal(r2.status, 200);
  assert.deepEqual([r2.body.claims[0].has_photo, r2.body.claims[0].photo_url], [true, null]);
});
