import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

// 14 Dec 2026 (Josh, Forage 88684): waiting retail lines say what they look like and how many come in a carton, with a
// one-tap "Yes, match this"; the carton count can come from other lines on the same invoice.
const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
const sib = { units: 12, names: ['Alter Eco - Blackout - Sea Salt', 'Alter Eco - Blackout - Total'], price: 65.64 };
const classic = { stock_item_id: 2911, name: 'Alter Eco - Blackout – Classic', match: 'range', shelf_price: 9.9, last_count: null, unit_cost_ex: null };
const superOpt = { stock_item_id: 2910, name: 'Alter Eco - Blackout – Super', match: 'name', shelf_price: 9.9 };
const base = (id, d, sku, extra) => ({ unmatched_id: id, status: 'open', department: 'Grocer', description: d, qty: 1, unit: null,
  invoice_unit_cost_ex: 65.64, carton_code: sku, ...extra });
function page(lines, cardExtra = {}) {
  const elements = new Map(), radios = [];
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '' }); return elements.get(id); };
  const ctx = vm.createContext({ location: { hash: '' }, localStorage: { getItem: () => null }, window: { scrollTo() {} },
    document: { getElementById: el, querySelector: () => null, querySelectorAll: () => radios, addEventListener() {} },
    fetch: async () => ({ ok: false, status: 500, json: async () => ({}) }) });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  ctx.card = { source_id: 'F1', supplier: 'Forage Company', department: 'Grocer', invoice_number: '88684', invoice_date: '2026-12-14', open: lines.length, lines, ...cardExtra };
  run('RETAIL={cards:[card],staff:["Fern"]};retailScreen("F1")');
  return { run, el, radios, html: () => el('app').innerHTML };
}

test('Forage: card says what each line looks like, with 12 per carton from the other Alter Eco lines', () => {
  const p = page([base(2454, 'Alter Eco Dark Blackout 80g', 'AE-BLA', { candidates: [classic], sibling_pack: sib }),
                  base(2455, 'Alter Eco Super Blackout 90% 75g', 'AE-SUP', { candidates: [superOpt], sibling_pack: sib })], { invoice_lines: 9 });
  const h = p.html();
  assert.match(h, /2 of 9 lines on this invoice need a match\. The rest booked by themselves\./);
  assert.match(h, /Invoice: 1 × \$65\.64 ex GST · code AE-BLA/);
  assert.match(h, /Looks like:<\/b> Alter Eco - Blackout – Classic <span class="muted">· same range in Square/);
  assert.match(h, /Looks like:<\/b> Alter Eco - Blackout – Super <span class="muted">· name matches/);
  assert.match(h, /<b>12 per carton<\/b> <span class="muted">· Alter Eco - Blackout - Sea Salt and Alter Eco - Blackout - Total on this invoice, same price \$65\.64, came 12 to a carton/);
  assert.equal(h.split('Yes, match this').length, 3);
  assert.match(h, /openRetail\(2454,'existing',&quot;2911&quot;\)/);
  assert.doesNotMatch(h, /Invoiced quantity|per invoice unit/);
});

test('Yes, match this: product already picked and pack box filled with the reason', () => {
  const p = page([base(2454, 'Alter Eco Dark Blackout 80g', 'AE-BLA', { candidates: [classic, superOpt], sibling_pack: sib })]);
  const radio = { value: '2911', checked: false };
  p.radios.push({ value: '2910', checked: false }, radio);
  p.run('openRetail(2454, "existing", "2911")');
  assert.equal(radio.checked, true);
  assert.equal(p.el('retail-units').value, 12);
  assert.match(p.el('retail-pack-why').textContent, /Filled in because Alter Eco - Blackout - Sea Salt and .* came 12 to a carton\./);
  assert.match(p.html(), /Classic <span class="muted">· same range in Square<\/span>/);
});

test('several options: no single suggestion, staff choose; none: find or new', () => {
  const p = page([base(1, 'Alter Eco Dark Blackout 80g', 'AE-BLA', { candidates: [classic, superOpt] }), base(2, 'Mystery jam', null, { candidates: [] })]);
  const h = p.html();
  assert.match(h, /2 possible matches\./);
  assert.match(h, /class="primary" onclick="openRetail\(1,'existing'\)">Choose the match/);
  assert.match(h, /No close match found\. Find the product searches Square too\./);
  assert.match(h, /openRetail\(2,'existing'\)">Find the product/);
  assert.doesNotMatch(h, /Looks like/);
  assert.match(h, /2 lines need a match\./);
});

test('barcode match is suggested even among several', () => {
  const p = page([base(1, 'Thing', '19300000000011', { candidates: [superOpt, { ...classic, barcode_match: true }] })]);
  assert.match(p.html(), /Looks like:<\/b> Alter Eco - Blackout – Classic <span class="muted">· barcode matches/);
});

test('sibling pack that disagrees with the last pack leaves the box blank', () => {
  const p = page([base(1, 'Alter Eco Dark Blackout 80g', 'AE-BLA', { candidates: [{ ...classic, last_count: 6 }], sibling_pack: sib })]);
  assert.doesNotMatch(p.html(), /per carton<\/b>/);
  p.run('openRetail(1, "existing")'); p.run('retailPackFill("2911")');
  assert.equal(p.el('retail-units').value, '');
  assert.match(p.el('retail-pack-why').textContent, /Not filled in/);
});

test('no sibling pack: card shows no carton line and the form behaves as before', () => {
  const p = page([base(1, 'Alter Eco Dark Blackout 80g', 'AE-BLA', { candidates: [classic] })]);
  assert.match(p.html(), /Looks like/);
  assert.doesNotMatch(p.html(), /per carton<\/b>/);
});
