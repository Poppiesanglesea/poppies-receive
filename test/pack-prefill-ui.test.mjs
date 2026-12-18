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
test('wording shows the invoice line and asks one item or a pack', () => {
  const p = page({ ...pouch, qty: 2 });
  assert.match(p.html(), /Invoice: 2 × \$21\.71 ex GST per case/);
  assert.match(p.html(), /Is <b>\$21\.71<\/b> for 1 case of several items, or for one item\?/);
  assert.match(p.html(), /Items you sell from 1 case/);
  assert.match(p.html(), /Not how many arrived \(that’s the 2 on the invoice\)/);
  assert.doesNotMatch(p.html(), /sellable units came in/);
  const top = page({ description: 'Top Dogs 10 Minute Games Set [4]', unit: null, qty: 4, invoice_unit_cost_ex: 6.82 });
  assert.match(top.html(), /Invoice: 4 × \$6\.82 ex GST<\/b>/);
  assert.match(top.html(), /Is <b>\$6\.82<\/b> for one item, or for a pack\?/);
  assert.match(top.html(), /Items you sell from each \$6\.82/);
  assert.match(page({ ...pouch, unit: 'EA' }).html(), /usually one item/);
});
test('19 Dec Top Dogs: the booked total is shown, so 4 per item reads as 16', () => {
  const p = page({ description: 'Top Dogs 10 Minute Games Set [4]', unit: null, qty: 4, invoice_unit_cost_ex: 6.82 });
  p.el('retail-units').value = '4'; p.run('retailEach()');
  assert.match(p.el('retail-each').textContent, /This books 16 items, each one \$1\.71 ex GST/);
  p.run('retailSetUnits(1)');
  assert.equal(String(p.units()), '1');
  assert.match(p.el('retail-each').textContent, /This books 4 items, each one \$6\.82 ex GST/);
  p.run('retailSetUnits(null)');
  assert.equal(p.units(), '');
});
test('19 Dec Movie Fan: price that fits one item at the shelf price fills 1; a carton price does not', () => {
  const line = { description: 'Movie Fan Trivia Box [4]', unit: null, qty: 4, invoice_unit_cost_ex: 9.09 };
  const p = page(line, [{ stock_item_id: null, square_only: true, square_variation_id: 'A'.repeat(24), name: 'Trivia Box – Movie Fan', shelf_price: 19.99 }]);
  p.run(`retailPackFill("sq:${'A'.repeat(24)}")`);
  assert.equal(p.units(), 1);
  assert.match(p.why(), /\$9\.09 fits one item that sells for \$19\.99/);
  const q = page({ ...line, invoice_unit_cost_ex: 54 }, [{ stock_item_id: 7, name: 'Trivia Box', shelf_price: 19.99 }]);
  q.run('retailPackFill("7")');
  assert.equal(q.units(), '');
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
