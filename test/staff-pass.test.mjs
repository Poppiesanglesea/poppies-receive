// Staff Home passes in delivery-app (25 Dec 2026): staff access only, decided by the database, and fail closed.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { test } from 'node:test';
import { ConfigUnavailable, makeCfg, whoFromHeaders } from '../supabase/functions/delivery-app/auth.ts';
import { makeStaffPass } from '../supabase/functions/delivery-app/staff-pass.ts';

const DEV = 'd'.repeat(48), OWN = 'e'.repeat(48), PASS = 'a'.repeat(48);
const hdr = o => ({ get: n => o[n] ?? null });
const cfg = makeCfg(async k => ({ value: { delivery_device_key: DEV, delivery_owner_key: OWN }[k], error: null }));
function setup(answer = async () => ({ data: true, error: null })) {
  const asked = []; let at = 0;
  const pass = makeStaffPass(sha => { asked.push(sha); return answer(sha); }, { now: () => at });
  return { asked, tick: ms => { at += ms; }, who: async h => pass(hdr(h), await whoFromHeaders(hdr(h), cfg)) };
}

test('the existing staff and owner keys work as before and never ask about a pass', async () => {
  const s = setup();
  assert.deepEqual(await s.who({ 'x-device-key': DEV }), { device: true, owner: false });
  assert.deepEqual(await s.who({ 'x-owner-key': OWN }), { device: true, owner: true });
  assert.deepEqual(await s.who({ 'x-device-key': 'junk' }), { device: false, owner: false });
  assert.deepEqual(await s.who({}), { device: false, owner: false });
  assert.equal(s.asked.length, 0);
});
test('a pass is staff only, even sent as an owner key, and only its fingerprint is looked up', async () => {
  const s = setup();
  assert.deepEqual(await s.who({ 'x-device-key': PASS }), { device: true, owner: false });
  assert.deepEqual(s.asked, [createHash('sha256').update(PASS).digest('hex')]);
  assert.deepEqual(await s.who({ 'x-owner-key': PASS }), { device: false, owner: false });
  assert.deepEqual(await s.who({ 'x-device-key': PASS, 'x-owner-key': PASS }), { device: true, owner: false });
});
test('a good answer is kept 20 seconds; a no is never kept', async () => {
  let ok = true; const s = setup(async () => ({ data: ok, error: null }));
  await s.who({ 'x-device-key': PASS }); ok = false;
  s.tick(19000); assert.equal((await s.who({ 'x-device-key': PASS })).device, true); assert.equal(s.asked.length, 1);
  s.tick(1001); assert.equal((await s.who({ 'x-device-key': PASS })).device, false);
  ok = true; assert.equal((await s.who({ 'x-device-key': PASS })).device, true);
});
test('a failed lookup is a 503, and a missing function is just a wrong key', async () => {
  await assert.rejects(setup(async () => ({ data: null, error: { code: '57014' } })).who({ 'x-device-key': PASS }), ConfigUnavailable);
  await assert.rejects(setup(async () => { throw new Error('network'); }).who({ 'x-device-key': PASS }), ConfigUnavailable);
  for (const code of ['PGRST202', '42883']) assert.equal((await setup(async () => ({ data: null, error: { code } })).who({ 'x-device-key': PASS })).device, false);
  assert.equal((await setup(async () => ({ data: 'true', error: null })).who({ 'x-device-key': PASS })).device, false, 'only a real true counts');
});
