// Today: full-width "Deliveries to finish" bar at the top, shown only while jobs are open (14 Dec 2026).
// 16 Dec 2026: it also counts retail matches and opens the Deliveries tab, where the list now lives.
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
const job = (id, kind, status = 'open') => ({ id, kind, status, info: {}, parts: [] });
const card = (sid, tasks) => ({ source_id: sid, supplier: 'S ' + sid, invoice_date: '2026-12-14', tasks, boxes: [] });

test('bar counts open tag and count jobs across deliveries', () => {
  const p = page();
  p.run(`dlvBar(${JSON.stringify([card('A', [job(1, 'tag'), job(2, 'count')]), card('B', [job(3, 'tag'), job(4, 'hold')])])})`);
  assert.match(p.bar(), /<button class="primary dlv-bar" onclick="openDlvList\(\)">3 jobs on 2 deliveries to finish<small>Opens the Deliveries tab<\/small><\/button>/);
});

test('singular wording for one job on one delivery', () => {
  const p = page();
  p.run(`dlvBar(${JSON.stringify([card('A', [job(1, 'count')])])})`);
  assert.match(p.bar(), />1 job on 1 delivery to finish</);
});

test('no bar when nothing is open', () => {
  const p = page();
  p.run(`dlvBar([])`);
  assert.equal(p.bar(), '');
});

test('retail deliveries waiting for matches are counted too', () => {
  const p = page();
  p.run(`workState = { view: VIEW, retail: [{ source_id: 'R', open: 2 }, { source_id: 'Q', open: 0 }] }`);
  p.run(`dlvBar(${JSON.stringify([card('A', [job(1, 'tag')])])})`);
  assert.match(p.bar(), />3 jobs on 2 deliveries to finish</);
  p.run(`dlvBar([])`);
  assert.match(p.bar(), />2 jobs on 1 delivery to finish</);
});

test('tapping the bar opens the Deliveries tab with the list open', () => {
  const p = page();
  p.run(`var went; goTab = t => { went = t; }; openDlvList()`);
  assert.equal(p.run('went'), 'deliveries');
  assert.equal(p.run('FIN_OPEN'), true);
});

test('a failed read shows Try again on the bar, never an empty queue', () => {
  const p = page();
  p.run(`dlvBar(null)`);
  assert.match(p.bar(), /Couldn&#39;t load deliveries to finish[\s\S]*loadDeliveries\(\)">Try again/);
});
