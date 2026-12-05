// Café waiting lines (Josh only): the screen calls only /owner/cafe-lines routes, needs a Check before Book, refuses a
// changed form, re-sends the same op_id after an uncertain reply, and the home button only appears for the owner.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
const script = html.match(/<script>([\s\S]*?)<\/script>/)[1];
const item = { stock_item_id: 482, name: 'Vanilla Topping', count_unit: 'L', cost_per_count_unit: 3.99, packs_this_supplier: [] };
const line = { id: 2174, status: 'open', description: 'Arkadia Vanilla Syrup 1L', qty: 1, unit: 'Item', unit_price: 15.4 };
const card = { source_id: 'inv', supplier: 'Industry Beans', invoice_number: 'INV-1', invoice_date: '2026-11-30', open: 1, lines: [line] };

function setup(answer) {
  const elements = new Map(), calls = [];
  const el = id => { if (!elements.has(id)) elements.set(id, { value: '', innerHTML: '', textContent: '', checked: false, disabled: false }); return elements.get(id); };
  const ctx = vm.createContext({
    location: { hash: '' }, localStorage: { getItem: () => null }, window: { scrollTo() {} },
    document: { getElementById: el, querySelector: () => null, addEventListener() {} },
    crypto: { randomUUID: () => '6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b' },
    fetch: async (url, options = {}) => {
      calls.push({ url, body: options.body ? JSON.parse(options.body) : null });
      const [status, body] = await answer(url, options.body ? JSON.parse(options.body) : null, calls.length);
      return { ok: status === 200, status, json: async () => body };
    },
  });
  const run = s => vm.runInContext(s, ctx);
  run(script);
  run(`CAFE.cards=${JSON.stringify([card])}`);
  return { run, el, calls, open: () => run('cafeCard("inv")') };
}

test('pick, check, book: owner routes only, same op_id on retry after an uncertain reply', async () => {
  let n = 0;
  const a = setup(async (url, body) => {
    if (url.includes('/suggest?')) return [200, { 2174: [item] }];
    if (url.endsWith('/preview')) return [200, { ok: true, stock_item: 'Vanilla Topping', count_unit: 'L', count_per_invoice_unit: 1, cost_per_count_unit: 15.4, would_book: [{ invoice_date: '2026-11-30', description: 'x', qty: 1, unit_price: 15.4 }], warnings: ['Cost works out at $15.40 per L'] }];
    if (url.endsWith('/map')) { n++; return n === 1 ? [503, { ok: false, code: 'uncertain', error: 'Tap it again' }] : [200, { ok: true, stock_item: 'Vanilla Topping', lines_booked: 1, count_per_invoice_unit: 1, count_unit: 'L' }]; }
    return [200, { cards: [] }];
  });
  await a.open();
  assert.match(a.calls[0].url, /\/owner\/cafe-lines\/suggest\?ids=2174$/);
  a.run('cafePickId(2174,482)');
  assert.match(a.el('cl2174').innerHTML, /How many L are in one Item/);
  a.el('cn2174').value = '1'; a.el('cm2174').value = 'Arkadia Vanilla Syrup 1L';
  await a.run('cafePreview(2174)');
  assert.match(a.el('cp2174').innerHTML, /Book it/);
  assert.match(a.el('cp2174').innerHTML, /Cost works out/);
  await a.run('cafeBook(2174)');
  assert.match(a.el('cbm2174').innerHTML, /Tap it again/);
  await a.run('cafeBook(2174)');
  const maps = a.calls.filter(c => c.url.endsWith('/map'));
  assert.equal(maps.length, 2);
  assert.equal(maps[0].body.op_id, maps[1].body.op_id, 'retry re-sends the same op_id');
  assert.ok(a.calls.every(c => c.url.includes('/functions/v1/owner-cafe-lines/owner/cafe-lines')), 'only the owner café function is called, never delivery-app');
  assert.match(a.el('cl2174').innerHTML, /Booked to <b>Vanilla Topping<\/b>/);
});

test('changing the amount after Check blocks Book until checked again', async () => {
  const a = setup(async (url) => url.includes('/suggest?') ? [200, { 2174: [item] }] : url.endsWith('/preview') ? [200, { ok: true, would_book: [], warnings: [] }] : [200, { ok: true }]);
  await a.open();
  a.run('cafePickId(2174,482)');
  a.el('cn2174').value = '1'; a.el('cm2174').value = 'Arkadia';
  await a.run('cafePreview(2174)');
  a.el('cn2174').value = '2';
  await a.run('cafeBook(2174)');
  assert.match(a.el('cbm2174').innerHTML, /Tap Check again/);
  assert.equal(a.calls.filter(c => c.url.endsWith('/map')).length, 0);
});

test('an empty amount is refused before any call', async () => {
  const a = setup(async () => [200, { 2174: [item] }]);
  await a.open();
  a.run('cafePickId(2174,482)');
  await a.run('cafePreview(2174)');
  assert.match(a.el('cp2174').innerHTML, /how much is in one invoice unit/);
  assert.equal(a.calls.length, 1, 'only the suggestions read');
});

test('the café button sits only in the owner-only row', () => {
  // 5 Dec tab bar: the row moved to the Josh tab, filled only after the server confirms the owner key
  // 5 Dec review: drawn by drawJoshButtons(), which joshTab calls only when the owner key is already confirmed
  // (OWNER_OK) or after /deliveries confirms it
  const i = html.indexOf('id="cafe-btn"'), fn = html.lastIndexOf('function drawJoshButtons()', i);
  assert.ok(i > 0 && fn > 0 && i - fn < 600, 'button is rendered by drawJoshButtons');
  assert.equal(html.split('id="cafe-btn"').length, 2, 'rendered in one place only');
  const calls = html.split('drawJoshButtons()').length - 1;
  assert.equal(calls, 3, 'defined once, called twice');
  assert.match(html, /if \(ready\) \{ drawJoshButtons\(\); joshCounts\(v\); \}/);
  assert.match(html, /if \(DLV\.owner !== true\) \{ TAB = "today"; return homeScreen\(\); \}\n  JOSH_N\.price = [^\n]*\n  drawJoshButtons\(\);/);
});
