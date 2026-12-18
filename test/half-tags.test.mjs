// Half/quarter shelf tags (17 Dec 2026, Josh): plain "half"/"quarter" wording, how the half price is worked out,
// "whole stays" when only the half moves, and Josh's own price for one half/quarter (owner key only, owner-tag-price).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const half = (o = {}) => ({ op: 51, name: 'Cauliflower Half – Organic', per: 'each', old: 4, new: 3.15, state: 'ready', ...o });
const job = (o = {}) => ({ id: 279, kind: 'tag', status: 'open', price_mode: 'apply_on_confirm', apply_state: 'ready',
  info: { name: 'Cauliflower Whole – Organic', old: 7.5, new: 5.7, per: 'each' }, parts: [half()], ...o });
function app(owner) {
  const els = new Map(), reqs = [];
  const el = id => { if (!els.has(id)) els.set(id, { value: '', innerHTML: '', textContent: '', focus() {} }); return els.get(id); };
  const ctx = vm.createContext({
    location: { hash: '' }, localStorage: { getItem: () => 'a'.repeat(48) }, window: { scrollTo() {} },
    document: { getElementById: el, addEventListener() {}, querySelector: () => null },
    fetch: async (url, o) => {
      reqs.push({ url, method: o?.method || 'GET', body: o?.body });
      if (/owner-tag-price/.test(url)) return { ok: true, status: 200, json: async () => ({ ok: true, status: 'custom', price: 3.5 }) };
      return { ok: true, status: 200, json: async () => ({ owner, staff: ['Fern'], cards: [] }) };
    },
    setTimeout: () => 0, clearTimeout() {}, history: { replaceState() {} }, encodeURIComponent, Date,
  });
  vm.runInContext(script, ctx);
  vm.runInContext(`DLV = { cards: [], staff: [], owner: ${owner} };`, ctx);
  return { ctx, el, reqs };
}
const settle = async (n = 8) => { for (let i = 0; i < n; i++) await new Promise(r => setImmediate(r)); };

test('whole + half: names the half, says both tags, shows the 55% rule', () => {
  const { ctx } = app(false), h = ctx.tagRows(job());
  assert.match(h, /\(\+ half tag\)/); assert.match(h, /Change both tags \(whole and half\) first\./);
  assert.match(h, /Both tags changed — update register/); assert.match(h, /55% of the whole price/);
  assert.doesNotMatch(h, /smaller tag/);
});
test('only the half moves (Papaya): whole stays, button names the half', () => {
  const { ctx } = app(false);
  const h = ctx.tagRows(job({ info: { name: 'Papaya Whole – Red', old: 4.7, new: 4.7, per: 'each' }, parts: [half({ name: 'Papaya Half – Red', old: 2.35, new: 2.6 })] }));
  assert.match(h, /Whole stays \$4\.70\. Only the half tag changes\./); assert.match(h, /Half tag changed — update register/);
  assert.doesNotMatch(h, /All 2 tags/);
});
test('Cauliflower case: whole in the register, half still to go', () => {
  const { ctx } = app(false), h = ctx.tagRows(job({ apply_state: 'partial' }));
  assert.match(h, /Whole price is in the register\. Half price is still to go\./);
  assert.match(h, /Half tag changed — update register/); assert.match(h, /not in the register yet/);
  assert.doesNotMatch(h, /Try again — smaller tags|Main price/);
});
test('a quarter says 30%; two parts say "half and quarter tags"', () => {
  const { ctx } = app(false);
  const h = ctx.tagRows(job({ parts: [half(), half({ op: 52, name: 'Cauliflower Quarter – Organic', old: 2.2, new: 1.75 })] }));
  assert.match(h, /\(\+ 2 half and quarter tags\)/); assert.match(h, /30% of the whole price/); assert.match(h, /All 3 tags changed/);
});
test('shop iPad: no custom price on a half; Josh: one per open half, none once it is in the register', () => {
  assert.doesNotMatch(app(false).ctx.tagRows(job()), /openPartCustom/);
  const { ctx } = app(true);
  assert.match(ctx.tagRows(job()), /openPartCustom\(51\)/);
  assert.match(ctx.tagRows(job({ apply_state: 'partial' })), /openPartCustom\(51\)/);
  for (const state of ['applied', 'applying', 'ambiguous', 'blocked', 'conflict', 'skipped'])
    assert.doesNotMatch(ctx.tagRows(job({ apply_state: 'partial', parts: [half({ state })] })), /openPartCustom/, state);
  assert.doesNotMatch(ctx.tagRows(job({ apply_state: 'applying' })), /openPartCustom/);
  assert.doesNotMatch(ctx.tagRows(job({ status: 'done', apply_state: 'applied' })), /openPartCustom/);
});
test("a half Josh priced says so, with the worked-out price", () => {
  const h = app(true).ctx.tagRows(job({ parts: [half({ new: 3.5, custom: true, worked_out: 3.15 })] }));
  assert.match(h, /Josh&#39;s price \(worked out \$3\.15\)|Josh's price \(worked out \$3\.15\)/); assert.doesNotMatch(h, /55% of the whole/);
});
test('a typed half price posts only to owner-tag-price /parts/:op; empty or unreadable sends nothing', async () => {
  const { ctx, el, reqs } = app(true);
  for (const v of ['', 'abc', '0']) { el('cpv51').value = v; ctx.savePartCustom(51); await settle(); }
  assert.equal(reqs.filter(r => /owner-tag-price/.test(r.url)).length, 0);
  el('cpv51').value = '$3.50'; ctx.savePartCustom(51); await settle();
  const sent = reqs.filter(r => /owner-tag-price/.test(r.url));
  assert.equal(sent.length, 1); assert.match(sent[0].url, /\/owner-tag-price\/parts\/51\/custom-price$/);
  assert.deepEqual(JSON.parse(sent[0].body), { price: 3.5 });
});
test('owner-tag-price routes /parts/:op to the half function and keeps /tasks/:id', () => {
  const src = readFileSync(new URL('../supabase/functions/owner-tag-price/index.ts', import.meta.url), 'utf8');
  assert.match(src, /\^\\\/\(tasks\|parts\)\\\/\(\\d\+\)\\\/custom-price\$/);
  assert.match(src, /delivery_tag_part_custom_price/); assert.match(src, /delivery_tag_custom_price/);
  assert.match(src, /if \(!w\.owner\) return json/);
});
