import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

// 9 Dec 2026: the pack box fills only when the facts agree with the invoice price; otherwise it stays blank.
const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
function page(line, candidates = []) {
  const elements = new Map();
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '' }); return elements.get(id); };
  const ctx = vm.createContext({ location: { hash: '' }, localStorage: { getItem: () => null }, window: { scrollTo() {} },
    document: { getElementById: el, querySelector: () => null, addEventListener() {} }, fetch: async () => ({ ok: false, status: 500, json: async () => ({}) }) });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  const full = { unmatched_id: 1, status: 'open', qty: 1, candidates, ...line };
  ctx.card = { source_id: 'inv', supplier: 'Bio Living', department: 'Grocer', invoice_number: '1', invoice_date: '2026-12-09', open: 1, lines: [full] };
  run('RETAIL={cards:[card],staff:["Fern"]};retailScreen("inv");openRetail(1,"existing")');
  return { run, el, units: () => el('retail-units').value, why: () => el('retail-pack-why').textContent, html: () => el('app').innerHTML };
}
const pouch = { description: 'Little Harvesters Puree Pouch - Turmeric Chicken 120g', unit: 'Case', invoice_unit_cost_ex: 21.71 };
const pouchOpt = { stock_item_id: 5, name: 'Pouch', last_count: 6, unit_cost_ex: 3.62, shelf_price: 5.5 };

test('Little Harvesters: catalogue fills 6 on open, and picking the product keeps 6 with both reasons', () => {
  const p = page({ ...pouch, catalogue_pack: { units_per_carton: 6, unit_cost_ex: 3.62, carton_cost_ex: 21.72 } }, [pouchOpt]);
  assert.equal(p.units(), 6);
  assert.match(p.why(), /catalogue says 6 per carton/);
  p.run('retailPackFill("5")');
  assert.equal(p.units(), 6);
  assert.match(p.why(), /last delivery .* had 6, and the supplier’s catalogue/);
  assert.match(p.el('retail-each').textContent, /each one \$3\.62 ex GST/);
});
test('wording uses the invoice unit and the price', () => {
  const p = page(pouch);
  assert.match(p.html(), /How many items do you sell from <b>1 case<\/b>\?/);
  assert.match(p.html(), /charges \$21\.71 ex GST for 1 case\. If a case holds 6, enter 6\. If the invoice already counts single items, enter 1\./);
  assert.doesNotMatch(p.html(), /sellable units came in/);
  assert.match(page({ ...pouch, unit: null }).html(), /from <b>each 1<\/b> on the invoice/);
  assert.match(page({ ...pouch, unit: 'EA' }).html(), /usually 1/);
});
test('no facts: blank', () => {
  const p = page(pouch);
  assert.equal(p.units(), '');
  assert.equal(p.why(), '');
});
test('a "(CTN 16)" line priced per pie is never filled with 16', () => {
  const pie = { description: 'Gluten Free Sausage Roll 140gm (CTN 16)', unit: null, invoice_unit_cost_ex: 5.3, printed_pack: 16 };
  const p = page({ ...pie, catalogue_pack: { units_per_carton: 16, unit_cost_ex: 5.3, carton_cost_ex: 84.8 } });
  assert.equal(p.units(), 1);
  assert.match(p.why(), /matches one item/);
  const q = page(pie);   // printed pack alone, no price to check it against
  assert.equal(q.units(), '');
  assert.match(q.why(), /mentions 16\. Check whether the price is for the carton or for one item/);
});
test('printed pack fills only when the price fits a known item cost', () => {
  const p = page({ description: 'Oatcakes (12)', unit: null, invoice_unit_cost_ex: 24, printed_pack: 12 }, [{ stock_item_id: 9, name: 'Oatcakes', unit_cost_ex: 2.05 }]);
  assert.equal(p.units(), '');
  p.run('retailPackFill("9")');
  assert.equal(p.units(), 12);
  assert.match(p.why(), /invoice text says 12 and the price fits/);
});
test('facts that disagree leave it blank and say why', () => {
  const p = page({ ...pouch, catalogue_pack: { units_per_carton: 6, unit_cost_ex: 3.62, carton_cost_ex: 21.72 } },
    [{ stock_item_id: 5, name: 'Pouch', last_count: 12 }]);
  p.run('retailPackFill("5")');
  assert.equal(p.units(), '');
  assert.match(p.why(), /Not filled in: last delivery .* had 12, but the supplier’s catalogue says 6/);
});
test('last pack that no longer fits the price is not used', () => {
  const p = page(pouch, [{ stock_item_id: 5, name: 'Pouch', last_count: 12, unit_cost_ex: 3.62 }]);
  p.run('retailPackFill("5")');
  assert.equal(p.units(), '');
});
test('a number staff typed is never overwritten', () => {
  const p = page(pouch, [pouchOpt]);
  p.el('retail-units').value = '4'; p.run('retailForm.unitsTouched = true; retailPackFill("5")');
  assert.equal(p.units(), '4');
  assert.match(p.why(), /Suggested 6/);
});
