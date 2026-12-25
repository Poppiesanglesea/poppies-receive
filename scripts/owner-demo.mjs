#!/usr/bin/env node
// Poppie's Owner as one file that opens with no internet: the real owner page, the real Edge code (core.ts) and the real staff app,
// with a made-up database (owner-fixtures.mjs) and made-up staff answers (mock-staff-server.mjs). Nothing in it can reach a live system.
//   node scripts/owner-demo.mjs owner-demo.html
import { readFileSync, writeFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
const at = (p) => new URL('../' + p, import.meta.url), text = (p) => readFileSync(at(p), 'utf8'), png = (p) => 'data:image/png;base64,' + readFileSync(at(p)).toString('base64');
const swap = (t, pairs) => pairs.reduce((s, [a, b]) => { if (typeof a === 'string' ? !s.includes(a) : s.search(a) < 0) throw new Error("The pages have changed, so the demo wasn't built: " + a); return s.replaceAll(a, () => b); }, t);
const plain = (t) => t.replace(/^import .*\n/gm, '').replace(/^export (type .*\n)?/gm, '');
const F = 'supabase/functions/owner-home/', logo = png('icons/icon-192.png');
// each file keeps to itself, the way modules do
const wrap = (name, code, needs, gives) => `const ${name} = (({ ${needs} }) => {\n${code}\nreturn { ${gives} };\n})`;
const edge = [
  wrap('AUTH', plain(stripTypeScriptTypes(text(F + 'auth.ts'))), '', 'ConfigUnavailable, whoFromHeaders') + '({});',
  wrap('DAYS', plain(text(F + 'days.mjs')), '', 'addDays, dayView, melbourneDate, withMail') + '({});',
  wrap('MATCH', plain(text(F + 'match.js')), '', 'compare, tally') + '({});',
  wrap('CORE', plain(stripTypeScriptTypes(text(F + 'core.ts'))), 'ConfigUnavailable, whoFromHeaders, addDays, dayView, melbourneDate, withMail, compare, tally', 'handle') + '({ ...AUTH, ...DAYS, ...MATCH });'].join('\n');
const mock = text('scripts/mock-staff-server.mjs'), staffAnswers = mock.slice(mock.indexOf('const day ='), mock.indexOf('const types =')).replace('export async function app(', 'async function app(');
const mine = (t) => t.replace(/(?<![\w.])localStorage\b/g, '__demo.local').replace(/(?<![\w.])sessionStorage\b/g, '__demo.session').replace(/(?<![\w.])location(?=\.)/g, '__demo.location').replace(/(?<![\w.])fetch\(/g, '__demo.fetch(').replace(/(?<![\w.])history\.replaceState/g, '__demo.keep');
const links = /<link rel="(icon|apple-touch-icon|manifest|preconnect)"[^>]*>/g;
const staff = swap(mine(text('index.html')), [[links, ''], [/<link href="https:\/\/fonts[^>]*>/g, ''], ['icons/icon-192.png', logo], ['<script>\nconst API', '<script>const __demo = parent.STAFF_DEMO();</script>\n<script>\nconst API']]);

// runs in the demo page
function demo() {
  const KEY = 'e'.repeat(48), store = () => { const m = new Map(); return { getItem: (k) => m.has(k) ? m.get(k) : null, setItem: (k, v) => { m.set(k, String(v)); }, removeItem: (k) => { m.delete(k); }, key: (i) => [...m.keys()][i] ?? null, get length() { return m.size; }, clear: () => m.clear() }; };
  const local = store(); local.setItem('pd_owner', KEY);
  const reply = (status, body) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
  const rpc = ownerFixtures(); let mode = 'ok';
  window.OWNER_DEMO = { local, async fetch(url, o) {
    const path = new URL(url).pathname.replace(/^.*\/owner-home/, ''); await new Promise((r) => setTimeout(r, 120));
    if (mode === 'offline') throw new TypeError('offline');
    if (mode === 'panel' && ['/performance', '/deliveries'].includes(path)) return reply(503, { ok: false });
    if (mode === 'stale' && path === '/act') return reply(409, { ok: false, code: 'changed', error: 'This changed since you opened it. Nothing was saved. Check what it says now and try again.' });
    if (mode === 'removed') return reply(403, { ok: false, code: 'not_owner' });
    const out = await CORE.handle(rpc, async () => KEY, o.method, path, new Headers(o.headers), async () => JSON.parse(o.body));
    return reply(out.status, out.body);
  } };
  // ---- the staff app, opened from a decision
  const ago = (n) => day(-n), hold = (id, name, old, now, extra = {}) => ({ id, kind: 'hold', status: 'open', age_days: 1, info: { name, old, new: now, pct: Math.round((now / old - 1) * 100), per: 'each', ...extra } });
  const need = [{ id: 501, input: { description: 'Ceramic bird bath', qty: 2, unit_price: 48 }, decision: {}, price: null, note: 'Check the shelf price.', status: 'needs_josh', receipt_id: 'demo', delivery_receipts: { supplier: 'Clay Works', department: 'Garden', created_at: new Date().toISOString() } }];
  const line = (id, description, qty, unit, unit_price) => ({ id, status: 'open', description, qty, unit, unit_price, department: 'Cafe' });
  const answers = {
    '/deliveries': () => ({ owner: true, staff: STAFF, cards: [{ source_id: 'SYN-9', supplier: 'Synthetic Dry Goods', invoice_date: ago(1), invoice_number: 'T109', boxes: [], tasks: [hold(401, 'Tahini 500 g', 9.5, 11.2), hold(402, 'Honey 1 kg', 18, 21.5)] }, { source_id: 'SYN-8', supplier: 'Synthetic Produce', invoice_date: ago(2), invoice_number: 'T108', boxes: [], tasks: [hold(403, 'Cherries', 14, 19.9, { per: 'kg' })] }, ...cards()] }),
    '/owner/needs': () => need, '/owner/awaiting': () => [{ line_id: 1, supplier: 'Clay Works', department: 'Garden', item: 'Terracotta saucer', variation: 'Regular', sku: 'DEMO1', unit_cost_ex: 6, days_waiting: 3 }],
    '/owner/awaiting-retail': () => [{ stock_item_id: 9001, name: 'Beeswax candle', department: 'Gift Store', state: 'variable', square_item: 'Beeswax candle', square_variation: 'Regular', supplier: 'Synthetic Gifts', last_cost_ex: 7, last_unit: 'each', last_invoice_date: ago(4), last_delivery: ago(4), first_delivery: ago(4) }],
    '/owner/cafe-lines': () => ({ cards: [{ source_id: 'SYN-C1', supplier: 'Gumtree Dairy', invoice_number: 'G77', invoice_date: ago(2), open: 3, lines: [line(601, 'Cultured butter 2 kg', 1, 'each', 38), line(602, 'Thickened cream 5 L', 2, 'each', 31), line(603, 'Ricotta 1 kg', 2, 'each', 12)] }, { source_id: 'SYN-C2', supplier: 'Ridge Meats', invoice_number: 'R12', invoice_date: ago(3), open: 2, lines: [line(604, 'Bacon rindless', 5, 'kg', 17), line(605, 'Ham hock', 3, 'each', 9)] }] }) };
  const day = STAFF_ANSWERS.day, cards = STAFF_ANSWERS.cards, STAFF = STAFF_ANSWERS.STAFF;
  let go = '';
  window.STAFF_DEMO = () => { const l = store(); l.setItem('pd_owner', KEY); const loc = { hash: go, pathname: '/', search: '', reload() { }, replace: close, get href() { return 'demo'; }, set href(v) { close(); } };
    return { local: l, session: store(), location: loc, keep() { loc.hash = ''; }, async fetch(url, o = {}) {
      const u = new URL(url), p = u.pathname.replace(/^\/functions\/v1\/[a-z-]+/, '') || '/', m = o.method || 'GET'; await new Promise((r) => setTimeout(r, 60));
      if (m === 'GET' && Object.hasOwn(answers, p)) return reply(200, answers[p]());
      const [s, b] = await STAFF_ANSWERS.app(m, p + u.search, typeof o.body === 'string' ? JSON.parse(o.body) : null);
      return reply(s, b && !Array.isArray(b) && 'owner' in b ? { ...b, owner: true } : b); } }; };
  const $ = (id) => document.getElementById(id);
  function close() { $('demo-staff').hidden = true; $('demo-frame').srcdoc = ''; }
  addEventListener('DOMContentLoaded', () => {
    $('demo-mode').onchange = (e) => { mode = e.target.value; if (mode === 'ok' && !document.querySelector('#shell:not([hidden])')) { local.setItem('pd_owner', KEY); start(); } else if (mode === 'offline') recheck(); else document.querySelector('[data-do=refresh]')?.click(); };
    $('demo-back').onclick = close;
  });
  document.addEventListener('click', (e) => { const a = e.target.closest('a[href^="../"]'); if (!a) return; e.preventDefault(); go = a.getAttribute('href').slice(3); $('demo-frame').srcdoc = STAFF_PAGE; $('demo-staff').hidden = false; }, true);
}
const js = (v) => JSON.stringify(v).replace(/</g, '\\u003c');
const bar = `<style>#demo-bar{position:sticky;top:0;z-index:30;display:flex;gap:10px;align-items:center;justify-content:center;flex-wrap:wrap;background:#18181b;color:#fff;padding:6px 12px;font-size:14px}#demo-bar select,#demo-staff button{min-height:36px;border-radius:8px;border:0;padding:0 10px;background:#fff;color:#18181b;font:inherit}#cover{top:48px}#demo-staff{position:fixed;inset:0;z-index:40;background:#fff;display:flex;flex-direction:column}#demo-staff div{background:#18181b;color:#fff;padding:6px 12px;display:flex;gap:12px;align-items:center;font-size:14px}#demo-staff iframe{border:0;flex:1;width:100%}</style>
<div id="demo-bar"><span>Demo. Everything here is made up.</span><select id="demo-mode" aria-label="Try a problem"><option value="ok">Everything working</option><option value="panel">Two panels fail</option><option value="stale">Someone changed it first</option><option value="offline">No connection</option><option value="removed">Owner access removed</option></select></div>
<div id="demo-staff" hidden><div><button id="demo-back">Back to Owner</button><span>The real staff app, made-up data</span></div><iframe id="demo-frame" title="Staff app"></iframe></div>`;
const page = swap(mine(text('owner/index.html')).replaceAll('__demo.local', 'OWNER_DEMO.local').replaceAll('__demo.fetch', 'OWNER_DEMO.fetch').replaceAll('__demo.location', 'location').replaceAll('__demo.keep', 'history.replaceState'),
  [[links, ''], [/<meta http-equiv="Content-Security-Policy"[^>]*>/g, ''], ['../icons/icon-192.png', logo], ['<title>Poppie’s Owner</title>', '<title>Poppie’s Owner demo</title>'],
    ['<body>\n', `<body>\n${bar}\n<script>\n(() => {\n${edge}\n${text('scripts/owner-fixtures.mjs').replace(/^export /m, '')}\nconst STAFF_ANSWERS = (() => {\n${staffAnswers}\nreturn { app, day, cards, STAFF }; })();\nconst STAFF_PAGE = ${js(staff)};\n(${demo})();\n})();\n</script>\n`]]);
const out = process.argv[2] ?? 'owner-demo.html';
writeFileSync(out, page);
console.log(`${out}: ${(page.length / 1e6).toFixed(1)} MB. Open it in any browser, online or not.`);
