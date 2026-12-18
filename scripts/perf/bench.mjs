#!/usr/bin/env node
// Performance bench for Today, Deliveries, Back and the Josh tab (17 Dec 2026, Claude). SIMULATED: synthetic fixtures
// and modelled server delays, no network, no keys, no production data. Reproduce:
//   node scripts/perf/bench.mjs --page <index.html> --edge v51|v52 [--trials 5] [--out file.json]
// Delay model (from the live measurements recorded 5-6 Dec 2026): every request pays an Edge/network overhead, plus the
// route's database time; /today pays one overhead plus the slowest of its parts (as the live Edge does with Promise.all).
// --edge v52 also honours /today?skip=retail-lines (the change in this PR); v51 ignores it (today's live server).
import http from 'node:http';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
const { chromium } = createRequire(import.meta.url)('playwright');

const arg = (k, d) => { const i = process.argv.indexOf('--' + k); return i > 0 ? process.argv[i + 1] : d; };
const PAGE = arg('page', 'index.html'), EDGE = arg('edge', 'v51'), TRIALS = Number(arg('trials', 5)), OUT = arg('out', '');
const ONLY = arg('only', '');
const PROFILES = {
  normal: { over: 350, db: { '/notes': 20, '/shift': 20, '/calendar': 20, '/deliveries': 450, '/retail-lines': 900, '/recent': 250, '/recent-deliveries': 350, '/owner/attention': 120, '/owner/grocer-inbox': 200, '/owner/aged-jobs': 80, '/claims': 60, '/owner/awaiting': 80, '/owner/awaiting-retail': 150, '/order-requests': 60, '/prices/all': 250 }, def: 60 },
  slow:   { over: 1100, db: null, mult: 2.5, def: 150 },
};
PROFILES.slow.db = Object.fromEntries(Object.entries(PROFILES.normal.db).map(([k, v]) => [k, Math.round(v * 2.5)]));

// ---- matched synthetic fixtures (same for baseline and new)
const day = (d = 0) => new Date(Date.now() + d * 864e5).toLocaleDateString('en-CA', { timeZone: 'Australia/Melbourne' });
const STAFF = ['Fern', 'Rach', 'Sam'];
const tag = (id, age, name) => ({ id, kind: 'tag', status: 'open', age_days: age, info: { name, old: 4.5, new: 4.9, per: 'each' } });
const cnt = (id, age, d) => ({ id, kind: 'count', status: 'open', age_days: age, info: { description: d, qty: 1, unit: 'BOX', unit_price: 20 }, candidates: [] });
const CARDS = [
  { source_id: 'S1', supplier: 'Syn Produce', invoice_date: day(-1), invoice_number: 'A1', boxes: [], tasks: [tag(1, 1, 'Apples'), cnt(2, 1, 'Leeks')] },
  { source_id: 'S2', supplier: 'Syn Dairy', invoice_date: day(-3), invoice_number: 'A2', boxes: [], tasks: [tag(3, 3, 'Milk 2L')] },
  { source_id: 'S3', supplier: 'Syn Dry', invoice_date: day(0), invoice_number: 'A3', boxes: [], tasks: [tag(4, 0, 'Rice'), tag(5, 0, 'Oats')] },
  { source_id: 'S4', supplier: 'Syn Bakery', invoice_date: day(-2), invoice_number: 'A4', boxes: [], tasks: [cnt(6, 2, 'Bread')] },
  ...Array.from({ length: 8 }, (_, i) => ({ source_id: 'D' + i, supplier: 'Done Co ' + i, invoice_date: day(-i - 1), invoice_number: 'Z' + i,
    boxes: [], tasks: [{ id: 100 + i, kind: 'tag', status: 'done', age_days: 1, info: { name: 'x' } }] })),
  { source_id: 'P1', practice: true, supplier: 'Practice', invoice_date: day(-9), invoice_number: 'P', boxes: [], tasks: [tag(9, 9, 'Practice')] }];
const RETAIL = Array.from({ length: 5 }, (_, i) => ({ source_id: 'R' + i, supplier: 'Retail Co ' + i, department: 'Grocer', invoice_number: 'R' + i,
  invoice_date: day(-i), invoice_lines: 12, open: i < 3 ? 2 : 0, lines: Array.from({ length: 3 }, (_, j) => ({ unmatched_id: i * 10 + j,
    description: 'Line ' + j, status: i < 3 && j < 2 ? 'open' : 'setting_up', qty: 1, unit: 'each', candidates: [] })) }));
const FIX = {
  '/notes': () => ({ owner: false, staff: STAFF, done_today: [], open: [
    { id: 12, kind: 'heads_up', department: null, body: 'Coolroom door sticks.', state: 'open', created_by: 'Rach' },
    { id: 14, kind: 'use_soon', department: 'Cafe', item: 'Cream', use_by: day(3), qty: 2, state: 'open', created_by: 'Sam', body: '' }] }),
  '/deliveries': (o) => ({ owner: o, staff: STAFF, cards: CARDS }),
  '/retail-lines': () => ({ cards: RETAIL, staff: STAFF }),
  '/shift': () => ({ labels_ready: [], labels_printed: [], counts_done: [], low_arrived_today: [], tags_done_today: 3 }),
  '/calendar': (o) => ({ owner: o, notes: [], use_by: [], deliveries: {}, suppliers: [] }),
  '/recent': (o) => ({ owner: o, items: [] }),
  '/recent-deliveries': () => ({ months: [], recent: Array.from({ length: 30 }, (_, i) => ({ kind: 'invoice', id: 'r' + i, supplier: 'Rec Co ' + i, depts: ['Grocer'], date: day(-(i % 14)), invoice_number: 'N' + i, lines: 4, booked: 4 })) }),
  '/owner/attention': () => ({ ok: true, as_of: new Date().toISOString(), claims: { state: 'ok', count: 0, items: [] }, pricing: { state: 'ok', count: 0, items: [], engine_pending_over_3_days: 0 }, overdue: { state: 'ok', count: 0, items: [] }, automations: { state: 'ok', count: 0, items: [] }, unusual: { state: 'ok', count: 0, items: [], sales_checked: true } }),
  '/owner/grocer-inbox': () => ({ items: [] }),
  '/claims': (o) => ({ owner: o, claims: [] }),
};
const TODAY_PARTS = ['/notes', '/deliveries', '/retail-lines', '/shift', '/calendar'];

function server(profile) {
  const P = PROFILES[profile];
  const log = [];
  const delay = (p) => (P.db[p] ?? P.def) * (0.9 + Math.random() * 0.2);
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const html = readFileSync(PAGE, 'utf8');
  const srv = http.createServer(async (req, res) => {
    const url = new URL(req.url, 'http://x');
    const hdr = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*', 'access-control-max-age': '7200' };
    if (req.method === 'OPTIONS') { log.push({ t: Date.now(), m: 'OPTIONS', p: url.pathname }); await wait(P.over / 2); res.writeHead(204, hdr); return res.end(); }
    const fn = url.pathname.match(/^\/functions\/v1\/delivery-app(\/.*)?$/);
    if (fn) {
      const p = fn[1] || '/', owner = !!req.headers['x-owner-key'];
      log.push({ t: Date.now(), m: req.method, p: p + url.search });
      for await (const _ of req) {}
      let body;
      if (p === '/today') {
        const skip = EDGE === 'v52' ? (url.searchParams.get('skip') || '').split(',') : [];
        const parts = TODAY_PARTS.filter((x) => !skip.includes(x));
        const t = Math.max(...parts.map(delay));
        await wait(P.over + t);
        body = { ok: true, parts: Object.fromEntries(parts.map((x) => [x === '/calendar' ? `/calendar${'?from=' + url.searchParams.get('from') + '&to=' + url.searchParams.get('to')}` : x, { status: 200, body: FIX[x](owner) }])) };
      } else {
        await wait(P.over + delay(p));
        body = FIX[p] ? FIX[p](owner) : (req.method === 'GET' ? {} : { ok: true });
      }
      res.writeHead(200, { ...hdr, 'content-type': 'application/json' });
      return res.end(JSON.stringify(body));
    }
    if (url.pathname === '/' || url.pathname === '/index.html') {
      res.writeHead(200, { 'content-type': 'text/html' });
      return res.end(html.replaceAll(/https:\/\/[a-z0-9]+\.supabase\.co\/functions\/v1/g, `http://127.0.0.1:${srv.address().port}/functions/v1`));
    }
    res.writeHead(404); res.end();
  });
  return new Promise((r) => srv.listen(0, '127.0.0.1', () => r({ srv, log, port: srv.address().port })));
}

// Watches the screen from inside the page: when each part first shows fresh data, every next-job title seen, and the
// last change to the screen.
const WATCH = () => {
  const t0 = performance.now(); const m = window.__m = { first: null, job: [], last: 0, finish: null };
  const tick = () => {
    const t = performance.now() - t0, q = (s) => document.querySelector(s);
    const upd = !q('#today-upd')?.textContent.trim();
    const notes = q('#notes') && !/Loading/.test(q('#notes').textContent), bar = !!q('#dlv-bar')?.textContent.trim();
    if (upd && (notes || bar) && m.first == null) m.first = t;
    const j = q('#shift-next button')?.textContent || '';
    if (upd && j && m.job.at(-1)?.[1] !== j) m.job.push([t, j]);
    if (q('#finish-head') && m.finish == null) m.finish = t;
    const sig = (q('#app')?.innerHTML.length || 0) + '|' + (q('#today-upd')?.textContent || '');
    if (sig !== m.sig) { m.sig = sig; m.last = t; }
    requestAnimationFrame(tick);
  };
  requestAnimationFrame(tick);
};

const KEY = 'd'.repeat(48), OW = 'e'.repeat(48);
async function run(browser, profile, vp, scenario) {
  const { srv, log, port } = await server(profile);
  const ctx = await browser.newContext({ viewport: vp, deviceScaleFactor: 1, isMobile: vp.width < 600, hasTouch: true });
  const page = await ctx.newPage();
  const base = `http://127.0.0.1:${port}/`;
  const quiet = profile === 'slow' ? 3000 : 1500;
  const settle = async () => { let last = -1; for (;;) { await page.waitForTimeout(quiet); const l = await page.evaluate(() => window.__m.last); if (l === last) return; last = l; } };
  const owner = scenario === 'josh';
  // keys go straight into storage before the first load (no #key= setup visit, which would add a stray load)
  await page.addInitScript(([k, o]) => { try { localStorage.setItem('pd_key', k); if (o) localStorage.setItem('pd_owner', o); localStorage.setItem('pd_name', 'Fern'); } catch {} }, [KEY, owner ? OW : '']);
  await page.addInitScript(WATCH);
  const out = {};
  const count = (from) => log.filter((x) => x.t >= from && x.m !== 'OPTIONS').length;
  const paths = (from) => log.filter((x) => x.t >= from && x.m !== 'OPTIONS').map((x) => x.p.split('?')[0]);
  if (scenario === 'cold' || scenario === 'returning') {
    if (scenario === 'returning') { await page.goto(base); await settle(); }
    const t = Date.now(); await page.goto(base); await settle();
    const m = await page.evaluate(() => window.__m);
    Object.assign(out, { first: m.first, job: m.job.at(-1)?.[0] ?? null, final_job: m.job.at(-1)?.[1] ?? null, jobs_seen: m.job.map((x) => x[1]), full: m.last, requests: count(t), paths: paths(t) });
  } else if (scenario === 'deliveries' || scenario === 'back') {
    await page.goto(base); await settle();
    if (scenario === 'back') { await page.click('#tab-deliveries'); await settle(); }
    const t = Date.now();
    await page.evaluate(() => { const m = window.__m; m.finish = null; m.t1 = performance.now(); });
    if (scenario === 'deliveries') await page.click('#tab-deliveries');
    else { await page.locator('#finish button.big').first().click(); await page.waitForTimeout(300); await page.evaluate(() => { window.__m.t1 = performance.now(); window.__m.finish = null; }); await page.evaluate(() => homeScreen()); }   // the delivery screen's Back / Done for now
    await settle();
    const m = await page.evaluate(() => ({ ...window.__m, finish: window.__m.finish == null ? null : window.__m.finish, full: window.__m.last }));
    Object.assign(out, { finish: m.finish == null ? null : m.finish - m.t1, full: m.last - m.t1, requests: count(t), paths: paths(t) });
  } else if (scenario === 'josh') {
    await page.goto(base); await settle();
    const t = Date.now(); await page.evaluate(() => { window.__m.t1 = performance.now(); });
    await page.click('#tab-josh'); await settle();
    const m = await page.evaluate(() => window.__m);
    Object.assign(out, { full: m.last - m.t1, requests: count(t), paths: paths(t) });
  }
  await ctx.close(); srv.close();
  return out;
}

const med = (a) => { const s = a.filter((x) => x != null).sort((x, y) => x - y); return s.length ? Math.round(s[Math.floor((s.length - 1) / 2)]) : null; };
const browser = await chromium.launch();
const results = [];
const VPS = { phone: { width: 375, height: 740 }, ipad: { width: 820, height: 1180 } };
for (const profile of ['normal', 'slow']) for (const [vname, vp] of Object.entries(VPS))
  for (const sc of ['cold', 'returning', 'deliveries', 'back', 'josh']) {
    if (ONLY && !ONLY.split(',').includes(sc)) continue;
    const trials = [];
    for (let i = 0; i < TRIALS; i++) trials.push(await run(browser, profile, vp, sc));
    const row = { profile, device: vname, scenario: sc, trials: TRIALS,
      first_ms: med(trials.map((x) => x.first)), job_ms: med(trials.map((x) => x.job)), finish_ms: med(trials.map((x) => x.finish)),
      full_ms: med(trials.map((x) => x.full)), requests: med(trials.map((x) => x.requests)),
      final_job: trials[0].final_job, wrong_jobs_seen: [...new Set(trials.flatMap((x) => (x.jobs_seen || []).slice(0, -1)))], paths: trials[0].paths };
    results.push(row);
    console.log(JSON.stringify(row));
  }
await browser.close();
if (OUT) (await import('node:fs')).writeFileSync(OUT, JSON.stringify({ page: PAGE, edge: EDGE, at: new Date().toISOString(), results }, null, 1));
