// 6 Dec 2026: home-screen web apps on iPhone/iPad keep their own storage and have no address bar,
// so the "not set up" screen lets you paste the setup link instead of opening it.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];

function app() {
  const els = new Map(), store = {}; let reloads = 0;
  const el = id => { if (!els.has(id)) els.set(id, { value: '', innerHTML: '', textContent: '', className: '', insertAdjacentHTML(_, h) { this.innerHTML = h + this.innerHTML; } }); return els.get(id); };
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/poppies-receive/', reload() { reloads++; } },
    localStorage: { getItem: k => store[k] ?? null, setItem: (k, v) => { store[k] = String(v); }, removeItem: k => { delete store[k]; } },
    window: { scrollTo() {} },
    document: { getElementById: el, addEventListener() {}, querySelector: () => null },
    fetch: async () => ({ ok: false, status: 401, json: async () => ({}) }),
    setTimeout: () => 0, clearTimeout() {}, history: { replaceState() {} }, encodeURIComponent, Date, JSON, String,
  });
  vm.runInContext(script, ctx);
  return { ctx, el, store, reloads: () => reloads };
}
const settle = async (n = 4) => { for (let i = 0; i < n; i++) await new Promise(r => setImmediate(r)); };

test('not set up screen offers a paste box for the setup link', async () => {
  const { el } = app();
  await settle();
  assert.match(el('app').innerHTML, /isn't set up yet/);
  assert.match(el('app').innerHTML, /id="setup-link"/);
  assert.match(el('app').innerHTML, /onclick="setupFromLink\(\)"/);
});

test('pasting the setup link stores the device and owner keys and reloads', async () => {
  const { ctx, el, store, reloads } = app();
  await settle();
  const k = 'a1'.repeat(24), o = 'b2'.repeat(24);
  el('setup-link').value = `https://poppiesanglesea.github.io/poppies-receive/#key=${k}&owner=${o}`;
  vm.runInContext('setupFromLink()', ctx);
  assert.equal(store.pd_key, k);
  assert.equal(store.pd_owner, o);
  assert.equal(reloads(), 1);
});

test('pasting something else stores nothing and explains', async () => {
  const { ctx, el, store, reloads } = app();
  await settle();
  el('setup-link').value = 'hello';
  vm.runInContext('setupFromLink()', ctx);
  assert.equal(store.pd_key, undefined);
  assert.equal(reloads(), 0);
  assert.match(el('setup-msg').textContent, /doesn't look like the setup link/);
});
