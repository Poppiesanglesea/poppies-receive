// Josh's iPhone alerts (19 Dec 2026): Web Push crypto, owner-push function, Josh-tab screen, service worker, SQL.
// No network, no live data. Encryption is checked by decrypting as the phone would (node:crypto, written separately).
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import vm from 'node:vm';
const read = p => readFileSync(new URL('../' + p, import.meta.url), 'utf8');
const wp = await import('data:text/javascript,' + encodeURIComponent(stripTypeScriptTypes(read('supabase/functions/owner-push/webpush.ts'))));
const b64u = b => Buffer.from(b).toString('base64url');
const hm = (k, d) => crypto.createHmac('sha256', k).update(d).digest();

function phoneDecrypt(body, ua, authSecret) {   // RFC 8291 receiver side
  const salt = body.subarray(0, 16), rs = body.readUInt32BE(16), idlen = body[20], asPublic = body.subarray(21, 21 + idlen), ct = body.subarray(21 + idlen);
  assert.equal(rs, 4096); assert.equal(idlen, 65);
  const ecdh = ua.computeSecret(asPublic);
  const ikm = hm(hm(authSecret, ecdh), Buffer.concat([Buffer.from('WebPush: info\0'), ua.getPublicKey(), asPublic, Buffer.from([1])]));
  const prk = hm(salt, ikm);
  const cek = hm(prk, Buffer.from('Content-Encoding: aes128gcm\0\x01')).subarray(0, 16), nonce = hm(prk, Buffer.from('Content-Encoding: nonce\0\x01')).subarray(0, 12);
  const d = crypto.createDecipheriv('aes-128-gcm', cek, nonce); d.setAuthTag(ct.subarray(ct.length - 16));
  const pt = Buffer.concat([d.update(ct.subarray(0, ct.length - 16)), d.final()]);
  assert.equal(pt[pt.length - 1], 2, 'last-record delimiter');
  return pt.subarray(0, pt.length - 1).toString();
}
const phone = () => { const ua = crypto.createECDH('prime256v1'); ua.generateKeys(); return { ua, auth: crypto.randomBytes(16) }; };
function vapidPair() { const e = crypto.createECDH('prime256v1'); e.generateKeys(); return { pub: b64u(e.getPublicKey()), priv: b64u(e.getPrivateKey()) }; }

test('a payload encrypted for a phone decrypts on that phone, and only there', async () => {
  const p = phone(), msg = JSON.stringify({ title: 'Question from Greta', body: 'Is the Frog Rust Small $24.95?' });
  const body = Buffer.from(await wp.encryptPayload(new TextEncoder().encode(msg), b64u(p.ua.getPublicKey()), b64u(p.auth)));
  assert.equal(phoneDecrypt(body, p.ua, p.auth), msg);
  const other = phone();
  assert.throws(() => phoneDecrypt(body, other.ua, p.auth));
  const b2 = Buffer.from(await wp.encryptPayload(new TextEncoder().encode(msg), b64u(p.ua.getPublicKey()), b64u(p.auth)));
  assert.notDeepEqual(b2.subarray(0, 16), body.subarray(0, 16), 'fresh salt each time');
});
test('bad phone keys are refused before anything is sent', async () => {
  const p = phone();
  await assert.rejects(wp.encryptPayload(new Uint8Array([1]), b64u(Buffer.alloc(65)), b64u(p.auth)), /p256dh/);
  await assert.rejects(wp.encryptPayload(new Uint8Array([1]), b64u(p.ua.getPublicKey()), b64u(Buffer.alloc(8))), /auth/);
});
test('the VAPID token is ES256, signed by our key, for the push service origin, valid 12 hours, no personal details', async () => {
  const v = vapidPair(), now = 1797600000;
  const h = await wp.vapidAuth('https://web.push.apple.com/QW-abc?x=1', v.pub, v.priv, 'https://poppiesanglesea.github.io', now);
  const m = h.match(/^vapid t=([^.]+)\.([^.]+)\.([^,]+), k=(.+)$/); assert.ok(m);
  assert.equal(m[4], v.pub);
  assert.deepEqual(JSON.parse(Buffer.from(m[1], 'base64url')), { typ: 'JWT', alg: 'ES256' });
  assert.deepEqual(JSON.parse(Buffer.from(m[2], 'base64url')), { aud: 'https://web.push.apple.com', exp: now + 43200, sub: 'https://poppiesanglesea.github.io' });
  const raw = Buffer.from(v.pub, 'base64url');
  const key = crypto.createPublicKey({ key: { kty: 'EC', crv: 'P-256', x: b64u(raw.subarray(1, 33)), y: b64u(raw.subarray(33)) }, format: 'jwk' });
  assert.ok(crypto.verify('sha256', Buffer.from(m[1] + '.' + m[2]), { key, dsaEncoding: 'ieee-p1363' }, Buffer.from(m[3], 'base64url')));
  assert.doesNotMatch(read('supabase/functions/owner-push/index.ts'), /mailto:|@poppies|hotmail/i);
});
test('only real browser push services are accepted as a phone address', () => {
  for (const ok of ['https://web.push.apple.com/QW1', 'https://fcm.googleapis.com/fcm/send/x', 'https://updates.push.services.mozilla.com/wpush/v2/x', 'https://wns2-sy3p.notify.windows.com/w/?token=x'])
    assert.equal(wp.pushEndpointOk(ok), true, ok);
  for (const bad of ['http://web.push.apple.com/x', 'https://web.push.apple.com:8443/x', 'https://evil.com/web.push.apple.com', 'https://web.push.apple.com.evil.com/x',
    'https://xcolpextsojdtbfscvse.supabase.co/functions/v1/delivery-app', 'https://169.254.169.254/', null, 7, 'https://web.push.apple.com/' + 'a'.repeat(1001)])
    assert.equal(wp.pushEndpointOk(bad), false, String(bad));
});

// ---- owner-push function
const OWNER = 'a'.repeat(48), DEVICE = 'b'.repeat(48), SENDKEY = 'c'.repeat(48);
function fakeDb(state) {
  const calls = [];
  const from = (t) => {
    const f = { t, filters: [], op: 'select' };
    const q = {
      select: (_c, o) => { if (o?.head) f.head = true; return q; }, eq: (c, v) => { f.filters.push(['eq', c, v]); return q; }, is: (c, v) => { f.filters.push(['is', c, v]); return q; },
      lt: () => q, gt: () => q, not: () => q, order: () => q, limit: () => q,
      maybeSingle: async () => t === 'app_config' ? { data: { value: f.filters[0][2] === 'delivery_owner_key' ? OWNER : f.filters[0][2] === 'delivery_device_key' ? DEVICE : 'on' }, error: null } : { data: null, error: null },
      update: (v) => { f.op = 'update'; f.val = v; return q; }, upsert: async (v, o) => { calls.push({ t, op: 'upsert', val: v, o }); return { error: null }; },
      then: (res, rej) => { calls.push({ ...f }); let data = null;
        if (f.op === 'select' && t === 'owner_push_outbox') data = state.outbox.filter(m => !f.filters.some(([k, c, v]) => k === 'eq' && c === 'id' && m.id !== v));
        if (f.op === 'select' && t === 'owner_push_subscriptions') data = state.subs;
        return Promise.resolve({ data, error: null, count: state.subs.length }).then(res, rej); },
    };
    return q;
  };
  return { calls, from, rpc: async (n, a) => { calls.push({ rpc: n, a });
    if (n === 'owner_push_set_kinds') return { data: a.p_kinds, error: null };
    if (n === 'owner_push_send_key_ok') return { data: a.p_key === SENDKEY, error: null };
    if (n === 'owner_push_vapid') { if (!state.vapid && a.p_new) state.vapid = a.p_new; return { data: state.vapid ?? null, error: null }; }
    state.outbox.push({ id: 99, kind: 'test', title: a.p_title, body: a.p_body, url: './', attempts: 0 }); return { data: 99, error: null }; } };
}
function ownerFn({ subs = [], outbox = [], status = 201, vapid } = {}) {
  let handler; const sent = [];
  const state = { subs, outbox, vapid }, db = fakeDb(state);
  const E = { SUPABASE_URL: 'https://synthetic' };
  const src = stripTypeScriptTypes([read('supabase/functions/owner-push/auth.ts'), read('supabase/functions/owner-push/webpush.ts'), read('supabase/functions/owner-push/index.ts')].join('\n')
    .replace(/^import .*;$/mg, '').replace(/^export /mg, ''));
  vm.runInNewContext(src, { createClient: () => db, Deno: { env: { get: k => E[k] }, serve: f => { handler = f; } }, Response, Request, URL, Headers, Map, JSON, Date, Promise,
    TextEncoder, crypto: globalThis.crypto, atob, btoa, Uint8Array, String, Number, Math, Array, Error, console: { error() {} },
    fetch: async (url, o) => { sent.push({ url, headers: o.headers, body: o.body }); return new Response(null, { status: typeof status === 'function' ? status(url) : status }); } });
  const req = (method, path, headers = {}, body) => handler(new Request('https://x/functions/v1/owner-push' + path, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) }));
  return { db, sent, state, req };
}
const phoneSub = (id, host = 'web.push.apple.com') => { const p = phone(); return { id, endpoint: `https://${host}/p${id}`, p256dh: b64u(p.ua.getPublicKey()), auth: b64u(p.auth), _p: p }; };

test('the shop iPad, a wrong key and no key are refused; /send needs the database key', async () => {
  for (const h of [{ 'x-device-key': DEVICE }, { 'x-owner-key': DEVICE }, {}]) {
    const a = ownerFn();
    for (const [m, p] of [['GET', '/key'], ['GET', '/status'], ['POST', '/subscribe'], ['POST', '/test'], ['POST', '/unsubscribe']])
      assert.equal((await a.req(m, p, h, m === 'POST' ? {} : undefined)).status, 403, `${m} ${p}`);
    assert.equal(a.sent.length, 0);
  }
  const a = ownerFn({ outbox: [{ id: 1, kind: 'ask_josh', title: 't', body: 'b', url: './', attempts: 0 }], subs: [phoneSub(1)] });
  assert.equal((await a.req('POST', '/send', { 'x-poppies-push-key': OWNER })).status, 403);
  assert.equal((await a.req('POST', '/send', { 'x-owner-key': OWNER })).status, 403);
  assert.equal(a.sent.length, 0);
  assert.equal((await a.req('GET', '/health')).status, 200);
});
test('the VAPID key pair is made once, kept in the database, and reused; the page gets only the public half', async () => {
  const a = ownerFn();
  const k1 = await (await a.req('GET', '/key', { 'x-owner-key': OWNER })).json();
  assert.match(k1.public_key, /^[A-Za-z0-9_-]{87}$/); assert.equal(Buffer.from(k1.public_key, 'base64url')[0], 4);
  assert.equal(a.state.vapid.public, k1.public_key); assert.match(a.state.vapid.private, /^[A-Za-z0-9_-]{43}$/);
  assert.doesNotMatch(JSON.stringify(k1), new RegExp(a.state.vapid.private));
  const k2 = await (await a.req('GET', '/key', { 'x-owner-key': OWNER })).json(); assert.equal(k2.public_key, k1.public_key);
  const stored = vapidPair(), b = ownerFn({ vapid: { public: stored.pub, private: stored.priv } });
  assert.equal((await (await b.req('GET', '/key', { 'x-owner-key': OWNER })).json()).public_key, stored.pub);
  assert.equal(b.db.calls.filter(c => c.rpc === 'owner_push_vapid' && c.a.p_new).length, 0, 'never replaces a stored pair');
});
test('alert choices: only the three known kinds can be saved', async () => {
  const a = ownerFn();
  assert.equal((await a.req('POST', '/kinds', { 'x-owner-key': OWNER }, { kinds: ['ask_josh', 'everything'] })).status, 400);
  assert.equal((await a.req('POST', '/kinds', { 'x-device-key': DEVICE }, { kinds: [] })).status, 403);
  const r = await a.req('POST', '/kinds', { 'x-owner-key': OWNER }, { kinds: ['health', 'new_product'] });
  assert.deepEqual([...(await r.json()).kinds], ['new_product', 'health']);
  const c = a.db.calls.find(x => x.rpc === 'owner_push_set_kinds'); assert.deepEqual([...c.a.p_kinds], ['new_product', 'health']);
  assert.equal(a.db.calls.filter(x => x.op === 'upsert').length, 0, 'never writes app_config directly');
});
test('subscribe stores only a real push address with sane keys', async () => {
  const a = ownerFn(), s = phoneSub(1);
  const bad = await a.req('POST', '/subscribe', { 'x-owner-key': OWNER }, { subscription: { endpoint: 'https://evil.com/x', keys: { p256dh: s.p256dh, auth: s.auth } } });
  assert.equal(bad.status, 400);
  const ok = await a.req('POST', '/subscribe', { 'x-owner-key': OWNER }, { subscription: { endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, label: 'iPhone' });
  assert.equal(ok.status, 200);
  const up = a.db.calls.filter(c => c.op === 'upsert'); assert.equal(up.length, 1);
  assert.equal(up[0].val.endpoint, s.endpoint); assert.equal(up[0].val.disabled_at, null); assert.equal(up[0].o.onConflict, 'endpoint');
});
test('/send delivers each queued alert to every phone, readable on the phone, and marks it sent', async () => {
  const s1 = phoneSub(1), s2 = phoneSub(2, 'fcm.googleapis.com');
  const a = ownerFn({ subs: [s1, s2], outbox: [{ id: 5, kind: 'new_product', title: 'New product waiting on your price', body: 'Alfresco: Frog Rust Small', url: './', attempts: 0 }] });
  const r = await a.req('POST', '/send', { 'x-poppies-push-key': SENDKEY });
  assert.deepEqual(await r.json(), { sent: 1, phones: 2 });
  assert.deepEqual(a.sent.map(x => x.url), [s1.endpoint, s2.endpoint]);
  const h = a.sent[0].headers; assert.equal(h['Content-Encoding'], 'aes128gcm'); assert.equal(h.TTL, '86400'); assert.match(h.Authorization, /^vapid t=.+, k=/);
  const got = JSON.parse(phoneDecrypt(Buffer.from(a.sent[0].body), s1._p.ua, s1._p.auth));
  assert.deepEqual(got, { title: 'New product waiting on your price', body: 'Alfresco: Frog Rust Small', url: './', tag: 'new_product-5' });
  const upd = a.db.calls.find(c => c.t === 'owner_push_outbox' && c.op === 'update');
  assert.equal(upd.val.phones, 2); assert.ok(upd.val.sent_at); assert.equal(upd.val.attempts, 1); assert.equal(upd.val.last_error, null);
});
test('a removed phone (410) is switched off; a push-service error is retried later, not marked sent', async () => {
  const gone = ownerFn({ subs: [phoneSub(1)], outbox: [{ id: 5, kind: 'ask_josh', title: 't', body: 'b', url: './', attempts: 0 }], status: 410 });
  await gone.req('POST', '/send', { 'x-poppies-push-key': SENDKEY });
  assert.ok(gone.db.calls.find(c => c.t === 'owner_push_subscriptions' && c.op === 'update' && c.val.disabled_at));
  const err = ownerFn({ subs: [phoneSub(1)], outbox: [{ id: 5, kind: 'ask_josh', title: 't', body: 'b', url: './', attempts: 2 }], status: 500 });
  await err.req('POST', '/send', { 'x-poppies-push-key': SENDKEY });
  const upd = err.db.calls.find(c => c.t === 'owner_push_outbox' && c.op === 'update');
  assert.equal(upd.val.sent_at, null); assert.equal(upd.val.attempts, 3); assert.match(upd.val.last_error, /HTTP 500/);
});
test('Send a test queues a test alert and sends only that one', async () => {
  const a = ownerFn({ subs: [phoneSub(1)], outbox: [{ id: 4, kind: 'ask_josh', title: 'older', body: 'b', url: './', attempts: 0 }] });
  const r = await a.req('POST', '/test', { 'x-owner-key': OWNER }, {});
  assert.equal(r.status, 200);
  assert.equal(a.db.calls.find(c => c.rpc).rpc, 'owner_push_enqueue');
  assert.equal(a.sent.length, 1);
  const r2 = await ownerFn({ subs: [], outbox: [] }).req('POST', '/test', { 'x-owner-key': OWNER }, {});
  assert.equal(r2.status, 502);
});

// ---- page
const scripts = [...read('index.html').matchAll(/<script>([\s\S]*?)<\/script>/g)].map(m => m[1]);
function page({ owner = true, supported = true, permission = 'default', existing = null, reply = { ok: true, status: 200, body: { ok: true, public_key: 'BAAA', kinds: ['new_product', 'health'] } } } = {}) {
  const els = new Map(), reqs = [], app = { innerHTML: '' }; let registered = 0;
  const el = id => id === 'app' ? app : (els.has(id) || els.set(id, { value: '', innerHTML: '', textContent: '', disabled: false, focus() {}, style: {}, dataset: {}, hidden: false, classList: { toggle() {}, add() {}, remove() {}, contains: () => false }, setAttribute() {}, removeAttribute() {}, addEventListener() {}, querySelectorAll: () => [] }), els.get(id));
  const sub = { endpoint: 'https://web.push.apple.com/me', toJSON: () => ({ endpoint: 'https://web.push.apple.com/me', keys: { p256dh: 'BP', auth: 'au' } }), unsubscribe: async () => true };
  const reg = { pushManager: { getSubscription: async () => existing, subscribe: async () => sub } };
  const N = { permission, requestPermission: () => Promise.resolve('granted') };
  const ctx = vm.createContext({ location: { hash: '', pathname: '/' }, localStorage: { getItem: k => k === 'pd_owner' ? (owner ? 'a'.repeat(48) : null) : 'b'.repeat(48), removeItem() {}, setItem() {} },
    window: supported ? { scrollTo() {}, PushManager: function () {} } : { scrollTo() {} }, document: { getElementById: el, addEventListener() {}, querySelector: () => null, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    navigator: supported ? { userAgent: 'iPhone', serviceWorker: { register: async () => { registered++; return reg; }, ready: Promise.resolve(reg), getRegistration: async () => existing ? reg : undefined } } : { userAgent: 'iPhone' },
    Notification: N, atob, Uint8Array,
    fetch: async (url, o) => { reqs.push({ url, body: o?.body, method: o?.method }); const r = /owner-push/.test(url) ? reply : { ok: true, status: 200, body: [] }; return { ok: r.ok, status: r.status, json: async () => r.body }; },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, history: { replaceState() {} }, encodeURIComponent, Date, Intl, Math, JSON, Promise });
  for (const s of scripts) vm.runInContext(s, ctx);
  vm.runInContext('OWNER_OK = ' + owner + '; TAB = "josh";', ctx);
  return { ctx, app, reqs, N, registered: () => registered, pushes: () => reqs.filter(r => /owner-push/.test(r.url)) };
}
const settle = async (n = 30) => { for (let i = 0; i < n; i++) await new Promise(r => setImmediate(r)); };
test('only Josh sees the iPhone alerts button and screen', async () => {
  assert.match(read('index.html'), /OWNER_OK && OWNER \? '<button class="secondary" onclick="pushScreen\(\)">iPhone alerts<\/button>'/);
  const staff = page({ owner: false }); await staff.ctx.pushScreen(); assert.doesNotMatch(staff.app.innerHTML, /iPhone alerts/);
});
test('outside the home-screen app it explains how to add it, and registers nothing', async () => {
  const a = page({ supported: false }); await a.ctx.pushScreen();
  assert.match(a.app.innerHTML, /home-screen icon/); assert.match(a.app.innerHTML, /Add to Home Screen/);
  assert.equal(a.pushes().length, 0);
});
test('blocked alerts point to iPhone Settings', async () => {
  const a = page({ permission: 'denied' }); await a.ctx.pushScreen(); assert.match(a.app.innerHTML, /Settings app, tap Notifications/);
});
test('Turn on asks permission first, then registers the worker and saves this phone once', async () => {
  const a = page(); await a.ctx.pushScreen(); await settle();
  assert.match(a.app.innerHTML, /Turn on alerts/); assert.equal(a.registered(), 0, 'nothing registered just by opening the screen');
  let asked = 0; a.N.requestPermission = () => { asked++; a.N.permission = 'granted'; return Promise.resolve('granted'); };
  a.ctx.pushOn(); a.ctx.pushOn(); assert.equal(asked, 1, 'permission asked straight from the tap, once');
  await settle();
  assert.equal(a.registered(), 1);
  const subs = a.pushes().filter(r => /\/subscribe$/.test(r.url)); assert.equal(subs.length, 1);
  assert.deepEqual(JSON.parse(subs[0].body).subscription.endpoint, 'https://web.push.apple.com/me');
});
test('when on, it shows Send a test and Turn off; the test posts to the owner function', async () => {
  const a = page({ permission: 'granted', existing: { endpoint: 'https://web.push.apple.com/me', unsubscribe: async () => true } });
  await a.ctx.pushScreen(); await settle();
  assert.match(a.app.innerHTML, /Alerts are on for this phone/); assert.match(a.app.innerHTML, /Send a test/);
  assert.match(a.app.innerHTML, /id="pk-new_product"[^>]*checked/); assert.doesNotMatch(a.app.innerHTML, /id="pk-ask_josh"[^>]*checked/); assert.match(a.app.innerHTML, /id="pk-health"[^>]*checked/);
  await a.ctx.pushTest(); await settle();
  assert.equal(a.pushes().filter(r => /\/test$/.test(r.url) && r.method === 'POST').length, 1);
  assert.match(a.app.innerHTML, /Test sent/);
});

test('ticking an alert switch saves the ticked kinds', async () => {
  const a = page({ permission: 'granted', existing: { endpoint: 'https://web.push.apple.com/me', unsubscribe: async () => true } });
  await a.ctx.pushScreen(); await settle();
  vm.runInContext('setTimeout = (f) => { f(); return 1; }', a.ctx);
  a.ctx.document.getElementById('pk-new_product').checked = true; a.ctx.document.getElementById('pk-ask_josh').checked = true;
  a.ctx.pushKinds(); await settle();
  const k = a.pushes().filter(r => /\/kinds$/.test(r.url)); assert.equal(k.length, 1);
  assert.deepEqual(JSON.parse(k[0].body), { kinds: ['new_product', 'ask_josh'] });
});

// ---- service worker and SQL
test('the service worker shows every push and never handles page loads', () => {
  const sw = read('sw.js');
  assert.doesNotMatch(sw, /addEventListener\(\s*["']fetch/); assert.doesNotMatch(sw, /caches\./);
  const ls = {}; const shown = [];
  const self = { addEventListener: (n, f) => { ls[n] = f; }, registration: { scope: 'https://poppiesanglesea.github.io/poppies-receive/', showNotification: (t, o) => { shown.push([t, o]); return Promise.resolve(); } }, clients: { matchAll: async () => [], openWindow: async () => {} } };
  vm.runInNewContext(sw, { self, URL, JSON, String });
  for (const data of [{ json: () => ({ title: 'Question from Deb', body: 'b', tag: 'ask_josh-3' }), text: () => '' }, { json: () => { throw 0; }, text: () => 'plain' }, null])
    ls.push({ data, waitUntil() {} });
  assert.equal(shown.length, 3); assert.equal(shown[0][0], 'Question from Deb'); assert.equal(shown[1][1].body, 'plain'); assert.equal(shown[2][0], "Poppie's");
});
test('migration: locked tables, the three triggers only, alerts can never block staff work, rollback undoes it', () => {
  const m = read('db/migrations/20270116_owner_push.sql'), rb = read('db/rollback/20270116_owner_push_rollback.sql');
  assert.match(m, /enable row level security;[\s\S]*enable row level security;/); assert.match(m, /revoke all on public\.owner_push_subscriptions, public\.owner_push_outbox from anon, authenticated/);
  assert.match(m, /check \(kind in \('new_product', 'ask_josh', 'health', 'test'\)\)/);
  assert.equal((m.match(/create trigger/g) || []).length, 2);
  assert.equal((m.match(/exception when others then\s+raise warning/g) || []).length, 2);
  assert.match(m, /coalesce\(new\.created_by, ''\) <> 'Josh'/);
  assert.match(m, /is_fixture/);
  assert.doesNotMatch(m, /from public\.v_pipeline_health/, 'never runs the slow health view again');
  assert.doesNotMatch(m, /[0-9a-f]{32}/, 'no secret in the file'); assert.match(m, /vault\.create_secret\(encode\(extensions\.gen_random_bytes\(24\), 'hex'\), 'owner_push_send_key'/);
  for (const x of ['owner-push-send', 'owner-push-health', 'owner_push_new_product on public.new_stock_lines', 'owner_push_ask_josh on public.shift_notes', 'owner_push_outbox', 'owner_push_subscriptions', "key in ('owner_push', 'owner_push_kinds')", 'owner_push_vapid'])
    assert.ok(rb.includes(x), x);
});
