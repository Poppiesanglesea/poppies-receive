// Claude review fixes on PR 81 (staff flow). Synthetic data, no live data or writes.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
function page(reply = {}) {
  const elements = new Map();
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, className: '', style: {}, dataset: {}, isConnected: true }); return elements.get(id); };
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : null), setItem() {}, removeItem() {} },
    window: { scrollTo() {} }, navigator: {},
    document: { getElementById: el, querySelector: () => null, querySelectorAll: () => [], addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise,
    crypto: { randomUUID: () => 'x' }, fetch: async () => ({ ok: true, status: 200, json: async () => reply }),
  });
  vm.runInContext(script, ctx);
  return { run: s => vm.runInContext(s, ctx), el };
}

test('a use-by reminder without a department still finds the Grocer stock to deduct', async () => {
  const p = page({ target: { variation: 'V7', unit: 'each', balance: 6 } });
  p.run('SCREEN="waste-entry";wasteSession={results:[{stock_item_id:7,name:"Yoghurt",department:null}],seq:0}');
  await p.run('wastePick(0)');
  assert.equal(p.el('waste-dept').value, 'Grocer');
  assert.equal(p.run('wasteSession.target.variation'), 'V7');
  const q = page({ target: null });
  q.run('SCREEN="waste-entry";wasteSession={results:[{stock_item_id:9,name:"Bread",department:null}],seq:0}');
  await q.run('wastePick(0)');
  assert.equal(q.el('waste-dept').value, '');
  assert.equal(q.run('wasteSession.target'), null);
  const c = page({ target: { variation: 'X', unit: 'each', balance: 1 } });
  c.run('SCREEN="waste-entry";wasteSession={results:[{stock_item_id:9,name:"Bread",department:"Cafe"}],seq:0}');
  await c.run('wastePick(0)');
  assert.equal(c.el('waste-dept').value, 'Café');
  assert.equal(c.run('wasteSession.target'), null);
});
test('asking Josh about a delivery task returns to that delivery, on Cancel too', () => {
  const p = page();
  p.run('var shown=[];deliveryScreen=(sid,msg)=>shown.push([sid,msg]);drawNoteForm=()=>{};askJosh("Forage · Shelf tag","for")');
  assert.equal(p.run('NOTEF.back.delivery'), 'for');
  p.run('noteBack()');
  assert.equal(p.run('shown[0][0]'), 'for');
  p.run('askJosh("Product")');
  assert.equal(p.run('NOTEF.back'), null);
});
