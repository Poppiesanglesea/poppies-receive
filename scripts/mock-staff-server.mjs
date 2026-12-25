#!/usr/bin/env node
// Synthetic local server for hands-on review of the staff app (PR 81, guided staff flow). No network, no keys, no
// production data: index.html is served with every Supabase function URL rewritten to this server, which answers
// from in-memory synthetic data. Open it in any browser (phone/iPad sizes via devtools or the Claude browser pane).
//   node scripts/mock-staff-server.mjs [port]          then open http://127.0.0.1:<port>/#key=dddd…(48 d's)
// Failure modes for connection testing (GET /__mode?name=value, /__log shows writes, /__reset clears them):
//   waste=ok|lost|slow   low=ok|lost|slow   receipt=ok|lost|slow   lookup=ok|slow|fail   dup=1 (duplicate invoice)
import http from 'node:http';
import { readFileSync, existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join, extname } from 'node:path';

const root = fileURLToPath(new URL('..', import.meta.url));
const port = Number(process.argv[2] || 8781);
const base = `http://127.0.0.1:${port}`;
const day = (d = 0) => new Date(Date.now() + d * 864e5).toLocaleDateString('en-CA', { timeZone: 'Australia/Melbourne' });
const STAFF = ['Fern', 'Rach', 'Sam'];
const mode = { waste: 'ok', low: 'ok', receipt: 'ok', lookup: 'ok', dup: '0' };
let log = [];
const products = [
  { stock_item_id: 134, name: 'Rice Arborio 1kg', department: 'Grocer', supplier: 'Synthetic Dry Goods', barcode: '9300000000011' },
  { stock_item_id: 4, name: 'Leeks', department: 'Grocer', supplier: 'Synthetic Produce' },
  { stock_item_id: 50, name: 'Milk Full Cream 2L', department: 'Cafe', supplier: 'Dairy Co' },
  { stock_item_id: 77, name: 'Pasta Penne 500g', department: 'Grocer', supplier: 'Synthetic Dry Goods',
    open_request: { id: 9, status: 'on_order', requested_by: 'Rach', name: 'Pasta Penne 500g' } },
];
const notes = () => ({ owner: false, staff: STAFF, done_today: [], open: [
  { id: 12, kind: 'use_soon', department: 'Grocer', item: 'Rice Arborio 1kg', use_by: day(0), qty: 6, state: 'open', created_by: 'Fern', body: '' },
  { id: 14, kind: 'use_soon', department: 'Cafe', item: 'Milk Full Cream 2L', use_by: day(0), qty: 2, state: 'open', created_by: 'Sam', body: '' },
  { id: 13, kind: 'heads_up', department: null, body: 'Coolroom door sticks — push firmly.', state: 'open', created_by: 'Rach' }] });
const cards = () => [
  { source_id: 'SYN-1', supplier: 'Synthetic Produce', invoice_date: day(-3), invoice_number: 'T100', boxes: [], tasks: [
    { id: 201, kind: 'tag', status: 'open', age_days: 0, info: { name: 'Apples Pink Lady', old: 6.5, new: 6.9, per: 'kg' } },
    { id: 202, kind: 'count', status: 'open', age_days: 3, info: { description: 'Leeks DEC', qty: 1, unit: 'DEC', unit_price: 60 },
      candidates: [{ stock_item_id: 4, name: 'Leeks', count_unit: 'each', last_count: 36 }] }] },
  { source_id: 'PR-1', practice: true, supplier: 'Practice Supplier', invoice_date: day(-9), invoice_number: 'P1', boxes: [],
    tasks: [{ id: 301, kind: 'tag', status: 'open', age_days: 9, info: { name: 'Practice item', old: 1, new: 2, per: 'each' } }] }];
const wait = ms => new Promise(r => setTimeout(r, ms));

export async function app(method, path, body) {
  const [p, qs] = path.split('?'); const q = new URLSearchParams(qs || '');
  if (method !== 'GET') log.push({ at: new Date().toISOString(), method, path, body });
  if (p === '/today') return [200, { ok: true, parts: {} }];
  if (p === '/notes') return [200, notes()];
  if (p === '/deliveries') return [200, { owner: false, staff: STAFF, cards: cards() }];
  if (p === '/retail-lines') return [200, { cards: [] }];
  if (p === '/shift') return [200, { labels_ready: [], labels_printed: [], counts_done: [], low_arrived_today: [], tags_done_today: 0 }];
  if (p === '/calendar') return [200, { owner: false, notes: [], use_by: [], deliveries: {}, suppliers: [] }];
  if (p === '/recent') return [200, { owner: false, items: [] }];
  if (p === '/recent-deliveries') return [200, { months: [], recent: [
    { kind: 'invoice', id: 'r1', supplier: 'Synthetic Produce', depts: ['Grocer'], date: day(-1), invoice_number: 'T099', lines: 4, booked: 4 },
    { kind: 'invoice', id: 'r2', supplier: 'Dairy Co', depts: ['Cafe'], date: day(-2), invoice_number: 'D55', lines: 2, booked: 2 }] }];
  if (p === '/suppliers') return [200, { usual: ['Synthetic Produce', 'Hill Farm'], others: ['Dairy Co', 'Synthetic Dry Goods'] }];
  if (p === '/receipts' && method === 'POST') {
    if (mode.receipt === 'slow') await wait(25000);
    if (mode.receipt === 'lost') return [503, { error: 'Synthetic: no reply.' }];
    return [200, { id: 'rc1' }];
  }
  if (p.startsWith('/receipts/')) return [200, { id: 'rc1', status: 'ready', supplier: 'Synthetic Produce', extraction: {
    invoice_number: 'T100', invoice_date: day(0), supplier_printed: 'Synthetic Produce', duplicate_of: mode.dup === '1' ? 'T100' : null, uncertain: [],
    lines: [{ description: 'Leeks DEC', qty: 1, unit: 'DEC', unit_price: 60 }, { description: 'Apples Pink Lady', qty: 12, unit: 'kg', unit_price: 3.2 }] } }];
  if (p === '/order-items/search') {
    if (mode.lookup === 'slow') await wait(12000);
    if (mode.lookup === 'fail') return [503, { error: 'Synthetic outage' }];
    const t = (q.get('q') || '').toLowerCase();
    return [200, products.filter(x => x.name.toLowerCase().includes(t) || x.barcode === t)];
  }
  if (p === '/order-items/storeroom') return [200, { stock_item_id: Number(q.get('id')), units: 0 }];
  if (p.startsWith('/product-history/')) {
    if (mode.lookup === 'slow') await wait(12000);
    const id = Number(p.split('/').pop());
    return [200, { stock_item_id: id, deliveries: [{ supplier: 'Synthetic Dry Goods', invoice_date: day(-6), qty: 6, unit: 'each' }], shelf_changes: [] }];
  }
  if (p === '/prices/all') return [200, { ok: true, checked_at: new Date().toISOString(), rows: [
    { d: 'Grocer', s: 'Dry goods', i: 'Rice Arborio 1kg', p: 5.5, u: 'each' }, { d: 'Grocer', s: 'Fruit', i: 'Apples Pink Lady', p: 6.9, u: 'kg' }] }];
  if (p === '/wastage' && method === 'GET') {
    if (q.get('item')) {
      if (mode.lookup === 'slow') await wait(12000);
      if (mode.lookup === 'fail') return [503, { error: 'Synthetic outage' }];
      return [200, q.get('item') === '134' ? { target: { balance: 6, unit: 'each', variation: 'VAR-SYN-134' } } : { target: null }];
    }
    return [200, { owner: false, staff: STAFF, entries: log.filter(x => x.path === '/wastage' && x.saved).map(x => ({ ...x.body, at: x.at, status: 'logged' })) }];
  }
  if (p === '/wastage' && method === 'POST') {
    const me = log.at(-1);
    if (mode.waste === 'slow') await wait(25000);
    if (mode.waste === 'lost') { mode.waste = 'ok'; me.saved = true; return [503, { error: 'Synthetic: reply lost after saving.' }]; }
    const prior = log.find(x => x !== me && x.saved && x.path === '/wastage' && x.body.op === body.op);
    if (prior) return [200, { saved: true, replay: true }];
    const twin = log.find(x => x !== me && x.saved && x.path === '/wastage' && x.body.item === body.item && x.body.qty === body.qty);
    if (twin && !body.separate) return [409, { duplicate: true }];
    me.saved = true; return [200, { saved: true }];
  }
  if (p === '/order-requests' && method === 'GET') return [200, { owner: false, staff: STAFF, requests: [] }];
  if (p === '/order-requests' && method === 'POST') {
    if (mode.low === 'slow') await wait(25000);
    if (mode.low === 'lost') { mode.low = 'ok'; return [503, { ok: false, code: 'uncertain', error: 'Synthetic' }]; }
    return [200, { ok: true, request: { id: 7, name: body.free_text || products.find(x => x.stock_item_id === body.stock_item_id)?.name, requested_by: body.by, status: 'open' } }];
  }
  if (p === '/enquiries') return [200, { open: [], finished: [], staff: STAFF }];
  if (p === '/claims') return [200, { owner: false, claims: [] }];
  if (p.startsWith('/garden')) return [200, { ok: true, owner: false, staff: STAFF, products: [], reports: [] }];
  if (p === '/notes' && method === 'POST') return [200, { ok: true, note: { id: 99 } }];
  return [200, { ok: true }];
}

const types = { '.html': 'text/html', '.png': 'image/png', '.webmanifest': 'application/manifest+json', '.svg': 'image/svg+xml', '.json': 'application/json' };
if (process.argv[1] === fileURLToPath(import.meta.url)) http.createServer(async (req, res) => {
  const url = new URL(req.url, base);
  const send = (status, obj, type = 'application/json') => { res.writeHead(status, { 'content-type': type, 'access-control-allow-origin': '*', 'access-control-allow-headers': '*' }); res.end(type === 'application/json' ? JSON.stringify(obj) : obj); };
  if (req.method === 'OPTIONS') return send(204, '', 'text/plain');
  if (url.pathname === '/__mode') { for (const [k, v] of url.searchParams) mode[k] = v; return send(200, mode); }
  if (url.pathname === '/__log') return send(200, log);
  if (url.pathname === '/__reset') { log = []; Object.assign(mode, { waste: 'ok', low: 'ok', receipt: 'ok', lookup: 'ok', dup: '0' }); return send(200, { ok: true }); }
  const fn = url.pathname.match(/^\/functions\/v1\/[a-z-]+(\/.*)?$/);
  if (fn) {
    let raw = ''; for await (const c of req) raw += c;
    const [s, b] = await app(req.method, (fn[1] || '/') + url.search, raw ? JSON.parse(raw) : null);
    return send(s, b);
  }
  const file = url.pathname === '/' ? 'index.html' : url.pathname.slice(1);
  const full = join(root, file);
  if (!full.startsWith(root) || !existsSync(full)) return send(404, 'not found', 'text/plain');
  let data = readFileSync(full);
  if (file === 'index.html') data = data.toString().replaceAll(/https:\/\/[a-z0-9]+\.supabase\.co\/functions\/v1/g, base + '/functions/v1');
  send(200, data, types[extname(file)] || 'application/octet-stream');
}).listen(port, '127.0.0.1', () => console.log('Synthetic staff app on ' + base + '/#key=' + 'd'.repeat(48)));
