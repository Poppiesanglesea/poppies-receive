// 30 Nov 2026: weighed lines whose invoice already states the weight ("Onions BROWN 20 KG") must not ask staff to weigh them.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];

function app(info, checked) {
  const elements = new Map();
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', disabled: false, dataset: {}, textContent: '' }); return elements.get(id); };
  const ctx = vm.createContext({ location: { hash: '' }, localStorage: { getItem: () => 'a'.repeat(48) }, window: { scrollTo() {} },
    document: { getElementById: el, addEventListener() {}, querySelector: () => checked }, fetch: () => new Promise(() => {}) });
  vm.runInContext(script, ctx);
  ctx.__card = { source_id: 's', tasks: [{ id: 9, kind: 'count', status: 'open', info }] };
  vm.runInContext('DLV = { cards: [__card], staff: [], owner: false }', ctx);
  return { run: c => vm.runInContext(c, ctx), el };
}

test('invoiceKg reads the stated weight per invoice unit', () => {
  const a = app({}, null);
  const kg = i => a.run(`invoiceKg(${JSON.stringify(i)})`);
  assert.equal(kg({ description: 'Onions BROWN 20 KG - Harm MT WHITESTONE', unit: 'EA' }), 20);
  assert.equal(kg({ description: 'Turmeric 1KG - Rous Mill', unit: null }), 1);
  assert.equal(kg({ description: 'Ginger 500g', unit: 'EA' }), 0.5);
  assert.equal(kg({ description: 'Onion Brown Cafe', unit: 'Kg*' }), 1);
  assert.equal(kg({ description: 'Pork Dumplings 285g x 8 (Carton)', unit: null }), null);
  assert.equal(kg({ description: 'Leeks DEC - Foothill', unit: 'DEC' }), null);
});

test('picking a kg product fills in the invoice weight; picking a counted product clears it', () => {
  const kgItem = { value: '1779', dataset: { unit: 'kg', last: '20' } };
  const a = app({ description: 'Onions BROWN 20 KG - Harm MT WHITESTONE', qty: 1, unit: 'EA', unit_price: 72 }, kgItem);
  a.run('countUnit(9)');
  assert.equal(a.el('n9').value, '20');
  assert.match(a.el('u9').textContent, /filled in from the invoice/);
  a.run('document.querySelector = () => ({ value: "5", dataset: { unit: "each" } }); countUnit(9)');
  assert.equal(a.el('n9').value, '');
});

test('a number staff typed themselves is never overwritten', () => {
  const a = app({ description: 'Onions BROWN 20 KG', qty: 1, unit: 'EA' }, { value: '1779', dataset: { unit: 'kg' } });
  a.el('n9').value = '18';
  a.run('countUnit(9)');
  assert.equal(a.el('n9').value, '18');
});

test('new product with a stated weight preselects kg and fills it in', () => {
  const a = app({ description: 'Turmeric 1KG - Rous Mill', qty: 1, unit: null }, { value: '', dataset: { unit: '' } });
  a.run('countUnit(9)');
  assert.equal(a.el('n9').value, '1');
  assert.match(a.el('u9').innerHTML, /value="kg" selected/);
});
