// Page error log (18 Dec 2026): uncaught errors and unhandled rejections go to POST /client-errors, cleaned, in the
// background; held in local storage (max 10) when sending fails and sent after the next good reply. Synthetic only.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const tick = async (n = 8) => { for (let i = 0; i < n; i++) await new Promise(r => setImmediate(r)); };

function harness({ store = {}, clientErrors = () => 200 } = {}) {
  const elements = new Map(), calls = [], timers = [], listeners = {};
  const el = id => {
    if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, className: '', disabled: false, attrs: {}, setAttribute(k, v) { this.attrs[k] = v; } });
    return elements.get(id);
  };
  const ls = { pd_key: 'd'.repeat(48), ...store };
  const reply = (status, body) => ({ ok: status >= 200 && status < 300, status, json: async () => body });
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k in ls ? ls[k] : null), setItem: (k, v) => { ls[k] = String(v); }, removeItem: k => { delete ls[k]; } },
    window: { scrollTo() {}, addEventListener: (t, f) => { (listeners[t] ||= []).push(f); } }, navigator: {},
    document: { getElementById: el, querySelector: () => null, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: (f, ms) => { timers.push({ f, ms }); return timers.length; }, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise,
    crypto: { randomUUID: () => 'op-' + Math.random().toString(36).slice(2) },
    fetch: (url, opts = {}) => {
      const path = url.replace(/^https:\/\/[^/]+\/functions\/v1\/[^/]+/, '');
      calls.push({ path, method: opts.method || 'GET', headers: opts.headers, body: opts.body });
      if (path === '/client-errors') {
        const s = clientErrors();
        return s === 0 ? Promise.reject(new TypeError('Load failed')) : Promise.resolve(reply(s, s === 200 ? { ok: true } : { error: 'x' }));
      }
      return Promise.resolve(reply(200, path.startsWith('/today') ? { ok: true, parts: {} } : {}));
    },
  });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  const fire = (type, ev) => (listeners[type] || []).forEach(f => f(ev));
  const flushTimers = async () => { while (timers.length) { const t = timers.shift(); if (t.ms === 3000 || t.ms === 0) t.f(); } await tick(); };
  const sent = () => calls.filter(c => c.path === '/client-errors').map(c => JSON.parse(c.body).errors);
  return { run, el, calls, ls, timers, listeners, fire, flushTimers, sent };
}

test('an uncaught error is sent in the background, cleaned, without going through api()', async () => {
  const h = harness();
  await tick();
  const app = h.el('app').innerHTML;
  const before = h.run('READ_GEN');
  h.fire('error', { message: "TypeError: undefined is not an object (evaluating 'r.body.cards') at https://poppiesanglesea.github.io/?#key=" + 'f'.repeat(48) });
  h.fire('error', { message: "TypeError: undefined is not an object (evaluating 'r.body.cards') at https://poppiesanglesea.github.io/?#key=" + 'f'.repeat(48) });
  await h.flushTimers();
  const s = h.sent();
  assert.equal(s.length, 1, 'one request');
  assert.equal(s[0].length, 1, 'the same error twice is one entry');
  assert.equal(s[0][0].count, 2);
  assert.equal(s[0][0].kind, 'page');
  assert.equal(s[0][0].message, "TypeError: undefined is not an object (evaluating 'r.body.cards') at <link>");
  assert.ok(!h.calls.find(c => c.path === '/client-errors').body.includes('f'.repeat(20)), 'no key in what is sent');
  assert.equal(h.run('READ_GEN'), before, 'saved reads untouched (not a write through api())');
  assert.equal(h.el('app').innerHTML, app, 'staff see no change');
  assert.equal(h.ls.pd_errq, undefined, 'nothing left waiting');
});

test('dropped Wi-Fi is marked network; an unhandled rejection is caught too', async () => {
  const h = harness();
  await tick();
  h.fire('unhandledrejection', { reason: new TypeError('Load failed') });
  await h.flushTimers();
  assert.deepEqual(h.sent()[0].map(e => [e.kind, e.message]), [['network', 'TypeError: Load failed']]);
});

test('if sending fails, up to 10 wait in local storage and go after the next good reply; a /client-errors failure is never reported', async () => {
  let up = 0;
  const h = harness({ clientErrors: () => up });
  await tick();
  for (let i = 0; i < 12; i++) h.fire('error', { message: 'Error number ' + 'abcdefghijkl'[i] });
  await h.flushTimers();
  assert.equal(h.sent().length, 1, 'tried once');
  const held = JSON.parse(h.ls.pd_errq);
  assert.equal(held.length, 10, 'max 10 held');
  assert.ok(held.every(e => !/Load failed/.test(e.message)), 'the failed send was not itself reported');
  up = 200;
  await h.run('api("/recent")');
  await h.flushTimers();
  assert.equal(h.sent().length, 2, 'sent after a good reply');
  assert.equal(h.sent()[1].length, 10);
  assert.equal(h.ls.pd_errq, undefined);
});

test('errors held from an earlier visit are sent after the first good reply; "no key" is not a fault', async () => {
  const h = harness({ store: { pd_errq: JSON.stringify([{ kind: 'page', message: 'old', route: 'today', build: 'x', count: 1 }]) } });
  await tick(); await h.flushTimers();
  assert.ok(h.sent().some(b => b.some(e => e.message === 'old')));
  const n = h.sent().length;
  h.fire('unhandledrejection', { reason: new Error('no key') });
  await h.flushTimers();
  assert.equal(h.sent().length, n);
});
