// Guided shifts. No live data or writes.
// Synthetic data.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const script = readFileSync(new URL('../index.html', import.meta.url), 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
function page() {
  const elements = new Map();
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, className: '', style: {}, dataset: {} }); return elements.get(id); };
  const ctx = vm.createContext({
    location: { hash: '', pathname: '/' }, history: { replaceState() {} },
    localStorage: { getItem: k => (k === 'pd_key' ? 'd'.repeat(48) : null), setItem() {}, removeItem() {} },
    window: { scrollTo() {} }, navigator: {},
    document: { getElementById: el, querySelector: () => null, querySelectorAll: () => [], addEventListener() {}, createElement: () => ({ style: {} }), head: { appendChild() {} }, body: { appendChild() {} } },
    setTimeout: () => 0, clearTimeout() {}, setInterval: () => 0, clearInterval() {}, Intl, Date, Math, JSON, Promise,
    crypto: { randomUUID: () => 'x' }, fetch: async () => ({ ok: true, status: 200, json: async () => ({}) }),
  });
  vm.runInContext(script, ctx);
  return { run: s => vm.runInContext(s, ctx), bar: () => el('dlv-bar').innerHTML };
}
test('guide skips closed lines, separates roles and escapes names',()=>{
  const p=page();
  const next=p.run(`nextGuide({tasks:[{id:2,kind:"hold",status:"open"},
    {id:3,kind:"tag",status:"done"},{id:4,kind:"count",status:"open",info:{description:"<bread>"}}]})`);
  assert.match(next,/job-4/);
  assert.match(next,/1 left/);
  assert.match(next,/&lt;bread&gt;/);
  assert.match(p.run('nextGuide({lines:[{unmatched_id:1,status:"with_josh"},{unmatched_id:2,status:"open"}]},true)'),/job-2/);
});
test('gross margins use backend percentages only for owner price-only work',()=>{
  const p=page();
  p.run('var t={status:"open",info:{origin:"packaged",issue:"price",old:6,new:7,cogs_now:60,cogs_new:51.4}}');
  assert.equal(p.run('marginImpact(t)'),'');
  assert.match(p.run('DLV.owner=true; marginImpact(t)'),/40.0%.*48.6%/);
  for(const issue of ['mixed_lines','box_size','supplier_change','price_and_stock'])
    assert.equal(p.run('t.info.issue="'+issue+'";marginImpact(t)'),'');
  assert.equal(p.run('t.info.issue="price";t.info.cogs_now=null; marginImpact(t)'),'');
});
test('booked history requires exact stock id and both owner checks for cost',()=>{
  const p=page();
  p.run('var invoice={owner:true, lines:[{status:"waiting",stock_item_id:5},{status:"booked",stock_item_id:6},{status:"booked",stock_item_id:5,unit_price_ex_gst:9}]}');
  const read='bookedRows(invoice,{stock_item_id:5})';
  assert.equal(p.run(read).length,1);
  assert.doesNotMatch(p.run(read)[0],/GST/);
  assert.match(p.run('OWNER_OK=true;'+read)[0],/GST/);
  assert.doesNotMatch(p.run('invoice.owner=false;'+read)[0],/GST/);
});
test('markdown check never offered for expired, today, distant or non-grocery notes',()=>{
  const p=page();
  p.run('var n={id:5,kind:"use_soon",department:"Grocer"}');
  for(const d of [-1,0,3,4]) assert.equal(p.run('n.use_by=melDate('+d+');reviewControl(n)'),'');
  assert.match(p.run('n.use_by=melDate(2);reviewControl(n)'),/recordReview/);
  assert.equal(p.run('n.department="Garden";reviewControl(n)'),'');
});
test('stale refresh cannot redraw over an intervening form',async()=>{
  const p=page();
  assert.equal(await p.run(`(async()=>{
    let called=false;deliveryScreen=()=>called=true;
    fetchDeliveries=async()=>{VIEW++;return true};
    await refreshDelivery();return called;
  })()`),false);
});
test('questions are distinct from heads-ups and product names render as plain text',()=>{
  const p=page();
  assert.equal(p.run('isQuestion({kind:"heads_up",body:"Ask Josh: Stock"})'),false);
  assert.equal(p.run('isQuestion({kind:"unfinished",body:"Ask Josh: Stock"})'),true);
  assert.match(p.run('NOTES.staff=["Sam"]; askJosh("<item>"); document.getElementById("app").innerHTML'),/&lt;item&gt;/);
});
