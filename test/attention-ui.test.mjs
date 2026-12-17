// Josh tab "Needs your attention" panel (v51). Synthetic data; Today is not touched.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
const scripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map(m => m[1]);

function page(att, status = 200) {
  const elements = new Map(), calls = [];
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', focus() {}, style: {}, dataset: {}, classList: { toggle() {}, add() {}, remove() {}, contains: () => false }, setAttribute() {}, removeAttribute() {}, addEventListener() {}, querySelectorAll: () => [] }); return elements.get(id); };
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : k === 'pd_owner' ? 'e'.repeat(48) : null), setItem() {} },
    window: { scrollTo() {} }, navigator: {},
    document: { getElementById: el, querySelector: () => null, addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise, crypto: { randomUUID: () => 'x' },
    fetch: async (url) => { calls.push(url); return { ok: status < 300, status, json: async () => structuredClone(att) }; },
  });
  for (const s of scripts) vm.runInContext(s, ctx);
  vm.runInContext('TAB="josh"; OWNER_OK=true;', ctx);
  return { run: s => vm.runInContext(s, ctx), box: () => el('owner-attention').innerHTML, calls };
}
const OK = { state: 'ok', count: 0, items: [] };
const ALL_OK = { ok: true, as_of: '2026-12-17T08:40:00Z', claims: OK, pricing: { ...OK, engine_pending_over_3_days: 0 }, overdue: OK, automations: OK, unusual: { ...OK, sales_checked: true } };

test('all clear only when every area was checked', async () => {
  const p = page(ALL_OK); await p.run('ownerAttention(VIEW)');
  assert.match(p.box(), /All clear: nothing needs you right now/); assert.match(p.box(), /Checked 7:40/);
  const q = page({ ...ALL_OK, automations: { state: 'unavailable', count: null, items: [] } }); await q.run('ownerAttention(VIEW)');
  assert.doesNotMatch(q.box(), /All clear/);
  assert.match(q.box(), /Couldn’t check: automations needing a look\. Not an all clear for that/);
});

test('failed load says it is not an all clear', async () => {
  const p = page({ error: 'x' }, 503); await p.run('ownerAttention(VIEW)');
  assert.match(p.box(), /Couldn’t check what needs your attention\.<\/b> This is not an all clear/);
});

test('attention rows open the existing screens; overdue jobs open their delivery', async () => {
  const p = page({ ...ALL_OK,
    claims: { state: 'attention', count: 1, items: [{ supplier: 'Test Co', what: 'Short 2', age_days: 3 }] },
    pricing: { state: 'attention', count: 2, items: [{ supplier: 'Jam Co', what: 'Test jam', age_days: 1 }], engine_pending_over_3_days: 5 },
    overdue: { state: 'attention', count: 7, items: [{ supplier: 'Veg Co', what: 'Celery', kind: 'tag', age_days: 10, id: 5, source_id: 's1' }] },
    unusual: { state: 'attention', count: 1, items: [{ what: 'Square sales yesterday', detail: '200 dollars vs about 1000 on the same weekday' }] } });
  await p.run('ownerAttention(VIEW)');
  const h = p.box();
  assert.match(h, /Supplier claims open · 1<\/summary>[\s\S]*onclick="claimsScreen\(\)">Open/);
  assert.match(h, /Price decisions · 2 · 5 in pricing engine/); assert.match(h, /onclick="joshScreen\(\)"/);
  assert.match(h, /Staff jobs open 4\+ days · 7[\s\S]*agedDelivery\(&quot;s1&quot;,5\)[\s\S]*and 6 more/);
  assert.match(h, /Unusual sales or stock · 1[\s\S]*200 dollars vs about 1000/);
  assert.doesNotMatch(h, /All clear/);
});

test('Today has no attention panel and the old 4+ day list is gone from the Josh tab', () => {
  assert.doesNotMatch(html, /id="owner-aged"/);
  const today = html.slice(html.indexOf('function homeScreen'), html.indexOf('function homeScreen') + 4000);
  assert.doesNotMatch(today, /owner-attention|ownerAttention/);
});

test('malformed counts in the page never show all clear', async () => {
  for (const bad of [{ state: 'ok' }, { state: 'ok', count: null, items: [] }, { state: 'ok', count: '0', items: [{}] }, { state: 'ok', count: 3, items: [] }, { state: 'nope' }, null]) {
    const p = page({ ...ALL_OK, claims: bad }); await p.run('ownerAttention(VIEW)');
    assert.doesNotMatch(p.box(), /All clear/, JSON.stringify(bad));
    assert.match(p.box(), /Couldn’t check: supplier claims open/, JSON.stringify(bad));
  }
  const q = page({ ...ALL_OK, overdue: { state: 'attention', count: null, items: [{ what: 'Celery', age_days: 5 }] } }); await q.run('ownerAttention(VIEW)');
  assert.match(q.box(), /Staff jobs open 4\+ days · count unknown/);
});
