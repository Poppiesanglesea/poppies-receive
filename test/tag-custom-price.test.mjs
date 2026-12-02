// Josh's custom tag price (2 Dec 2026): only the owner device sees it; it posts only to owner-tag-price;
// an empty or unreadable price is never sent.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const tag = { id: 213, kind: 'tag', status: 'open', price_mode: 'apply_on_confirm', apply_state: 'ready', parts: [],
  info: { name: 'Pumpkin – Jap (Organic)', old: 4.5, new: 4.7, per: 'per kg' } };
function app(owner) {
  const els = new Map(), reqs = [];
  const el = id => { if (!els.has(id)) els.set(id, { value: '', innerHTML: '', textContent: '', focus() {} }); return els.get(id); };
  const ctx = vm.createContext({
    location: { hash: '' }, localStorage: { getItem: () => 'a'.repeat(48) }, window: { scrollTo() {} },
    document: { getElementById: el, addEventListener() {}, querySelector: () => null },
    fetch: async (url, o) => {
      reqs.push({ url, method: o?.method || 'GET', body: o?.body });
      if (/owner-tag-price/.test(url)) return { ok: true, status: 200, json: async () => ({ ok: true, status: 'custom', price: 4.9 }) };
      return { ok: true, status: 200, json: async () => ({ owner, staff: ['Fern'], cards: [{ source_id: 's', supplier: 'Biodynamic', invoice_date: '2026-11-30', tasks: [tag] }] }) };
    },
    setTimeout: () => 0, clearTimeout() {}, history: { replaceState() {} }, encodeURIComponent, Date,
  });
  vm.runInContext(script, ctx);
  vm.runInContext(`DLV = { cards: [], staff: [], owner: ${owner} };`, ctx);
  return { ctx, el, reqs };
}
const settle = async (n = 8) => { for (let i = 0; i < n; i++) await new Promise(r => setImmediate(r)); };

test('the shop iPad (no owner key) gets no custom price button', () => {
  const { ctx } = app(false);
  assert.doesNotMatch(ctx.tagCell(tag), /Custom price/);
});
test("Josh's phone gets the button, and a custom tag shows the worked-out price", () => {
  const { ctx } = app(true);
  assert.match(ctx.tagCell(tag), /Custom price/);
  assert.match(ctx.tagCell({ ...tag, info: { ...tag.info, new: 4.9, custom: true, worked_out: 4.7 } }), /worked out \$4\.70/);
});
test('a typed price posts only to owner-tag-price; an empty box sends nothing', async () => {
  const { ctx, el, reqs } = app(true);
  el('cv213').value = '';
  ctx.saveCustom(213); await settle();
  assert.equal(reqs.filter(r => /owner-tag-price/.test(r.url)).length, 0);
  el('cv213').value = '$4.90';
  ctx.saveCustom(213); await settle();
  const sent = reqs.filter(r => /owner-tag-price/.test(r.url));
  assert.equal(sent.length, 1);
  assert.match(sent[0].url, /\/owner-tag-price\/tasks\/213\/custom-price$/);
  assert.deepEqual(JSON.parse(sent[0].body), { price: 4.9 });
});
