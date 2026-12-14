// Packaged (RRP-led) price jobs from packaged_price_sweep (29 Nov 2026). They are ordinary "hold" jobs with
// info.origin = 'packaged' and a reason in info.note; box-size jobs carry no worked-out price (info.new absent).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const base = { source_id: 'inv-9', supplier: 'Unique Products', invoice_number: '1096652', invoice_date: '2026-11-11', open: 1 };
function app(tasks, { owner = true } = {}) {
  const els = new Map(), reqs = [];
  const el = id => { if (!els.has(id)) els.set(id, { value: '', innerHTML: '', className: '', disabled: false, textContent: '' }); return els.get(id); };
  const card = { ...base, tasks };
  const ctx = vm.createContext({
    location: { hash: '' }, localStorage: { getItem: () => 'a'.repeat(48) }, window: { scrollTo() {} },
    document: { getElementById: el, addEventListener() {}, querySelector: () => null },
    fetch: async (url, o) => {
      const path = url.replace(/^.*delivery-app/, ''); reqs.push({ path, method: o?.method || 'GET', body: o?.body });
      if (path === '/deliveries') return { ok: true, status: 200, json: async () => ({ owner, staff: ['Josh'], cards: [card] }) };
      if (/\/tasks\/\d+\/decide$/.test(path)) return { ok: true, status: 200, json: async () => ({ ok: true, status: 'approved' }) };
      return { ok: true, status: 200, json: async () => ({ owner, items: [], recent: [], months: [] }) };
    },
    setTimeout: () => 0, clearTimeout() {}, history: { replaceState() {} }, encodeURIComponent, Date,
  });
  vm.runInContext(script, ctx);
  return { ctx, el, reqs };
}
const settle = async (n = 6) => { for (let i = 0; i < n; i++) await new Promise(r => setImmediate(r)); };
const priceJob = (o = {}) => ({ id: 41, kind: 'hold', status: 'open', info: { origin: 'packaged', issue: 'price', name: 'Buderim Ginger - Ginger Honey & Lemon Chews 50g',
  per: 'each', old: 2.95, new: 3.4, pct: 15.25, note: 'Supplier cost 1.73 → 1.99 (15.0%). Check the supplier RRP.' }, ...o });
const boxJob = (o = {}) => ({ id: 42, kind: 'hold', status: 'open', info: { origin: 'packaged', issue: 'box_size', name: 'Gingerbread Folk - GF Christmas Minis',
  per: 'each', old: 14.5, note: 'Cost per item looks wrong (8.40 → 10.95). Check the box size on the invoice before pricing.' }, ...o });

async function josh(tasks, opts) {
  const a = app(tasks, opts); await settle(); await vm.runInContext('joshScreen()', a.ctx); return a;
}

test('price job shows the reason and a one-tap change to the worked-out price', async () => {
  const { el } = await josh([priceJob()]);
  const h = el('app').innerHTML;
  assert.match(h, /Supplier cost 1\.73 → 1\.99 \(15\.0%\)\. Check the supplier RRP\./);
  assert.match(h, /Change to \$3\.40/);
  assert.match(h, /Keep \$2\.95/);
  assert.match(h, /onclick="decide\(41,'approve',3\.4\)"/);
});

test('box-size job shows the reason, has no "Change to" button and never offers NaN', async () => {
  const { el } = await josh([boxJob()]);
  const h = el('app').innerHTML;
  assert.match(h, /Check the box size on the invoice before pricing/);
  assert.doesNotMatch(h, /Change to/);
  assert.doesNotMatch(h, /NaN/);
  assert.match(h, /No worked-out price/);
  assert.match(h, /Keep \$14\.50/);
  assert.match(h, /id="p42"/);
  assert.match(h, /onclick="decideTyped\(42\)"/);
});

test('box-size job: Set with an empty box is refused locally and sends nothing', async () => {
  const { ctx, el, reqs } = await josh([boxJob()]);
  const before = reqs.length;
  el('p42').value = '';
  await vm.runInContext('decideTyped(42)', ctx); await settle();
  assert.equal(reqs.filter(r => /decide$/.test(r.path)).length, 0);
  assert.ok(reqs.length >= before);
  assert.match(el('app').innerHTML, /Type the new price first/);
});

test('box-size job: a typed price is sent as typed', async () => {
  const { ctx, el, reqs } = await josh([boxJob()]);
  el('p42').value = '15.90';
  vm.runInContext('WHO = "Josh"', ctx);
  await vm.runInContext('decideTyped(42)', ctx); await settle();
  const d = reqs.find(r => /\/tasks\/42\/decide$/.test(r.path));
  assert.ok(d, 'decide request sent');
  const body = JSON.parse(d.body);
  assert.equal(body.price, 15.9); assert.equal(body.decision, 'approve');
});

test('staff (not owner) never see price holds or decision buttons', async () => {
  const { ctx, el } = app([priceJob(), boxJob()], { owner: false });
  await settle(); await vm.runInContext('fetchDeliveries()', ctx); vm.runInContext('deliveryScreen("inv-9")', ctx);
  const h = el('app').innerHTML;
  assert.doesNotMatch(h, /Leave these tags as they are/);
  assert.doesNotMatch(h, /Check the supplier RRP/);
  assert.doesNotMatch(h, /Check the box size on the invoice/);
  assert.doesNotMatch(h, /Josh is deciding/);
  assert.doesNotMatch(h, /onclick="decide\(/);
});

test('produce hold jobs without a note render exactly as before', async () => {
  const { el } = await josh([{ id: 7, kind: 'hold', status: 'open', info: { name: 'Zucchini – Organic', old: 16.2, new: 8.1, pct: -50, per: 'per kg' } }]);
  const h = el('app').innerHTML;
  assert.match(h, /Change to \$8\.10/);
  assert.match(h, /Worked-out price \$8\.10 \(50% change\)/);
  assert.doesNotMatch(h, /No worked-out price/);
});

test('the reason is HTML-escaped', async () => {
  const { el } = await josh([priceJob({ info: { ...priceJob().info, note: '<img src=x onerror=alert(1)>' } })]);
  assert.doesNotMatch(el('app').innerHTML, /<img/);
  assert.match(el('app').innerHTML, /&lt;img/);
});
