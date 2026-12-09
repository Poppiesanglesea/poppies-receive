#!/usr/bin/env node
// Screenshots of the pack size prefill (9 Dec 2026): real Chromium at iPhone size with index.html from this repo and
// synthetic /retail-lines replies. Any Supabase host is refused.  node scripts/shots-pack-prefill.mjs <screenshot-dir>
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const page_ = fileURLToPath(new URL('../index.html', import.meta.url));
const shots = process.argv[2];
const pouches = [
  { stock_item_id: 5, name: 'Little Harvesters - Puree Pouch 120g – Turmeric Chicken', last_count: 6, unit_cost_ex: 3.62, shelf_price: 5.5 },
  { stock_item_id: 6, name: 'Little Harvesters - Puree Pouch 120g – Free-Range Chicken, Pumpkin, Zucchini', last_count: 6, unit_cost_ex: 3.62, shelf_price: 5.5 },
  { square_only: true, square_variation_id: 'ABCDEFGHIJKLMNOPQRSTUVWX', name: 'Little Harvesters - Puree Pouch 120g – Chickpea, Flaxseeds', shelf_price: 5.5 }];
const lines = [
  { unmatched_id: 709, status: 'open', description: 'Little Harvesters Puree Pouch - Turmeric Chicken 120g', qty: 1, unit: 'Case', invoice_unit_cost_ex: 21.71,
    printed_pack: null, carton_code: 'LH060', catalogue_pack: { units_per_carton: 6, unit_cost_ex: 3.62, carton_cost_ex: 21.72 }, candidates: pouches },
  { unmatched_id: 2002, status: 'open', description: 'Gluten Free Sausage Roll 140gm (CTN 16)', qty: 16, unit: null, invoice_unit_cost_ex: 5.3,
    printed_pack: 16, carton_code: 'GFSR', catalogue_pack: { units_per_carton: 16, unit_cost_ex: 5.3, carton_cost_ex: 84.8 }, candidates: [] },
  { unmatched_id: 3001, status: 'open', description: 'Organic Oat Bar 40g', qty: 2, unit: 'Carton', invoice_unit_cost_ex: 30,
    printed_pack: null, carton_code: null, catalogue_pack: null, candidates: [{ stock_item_id: 8, name: 'Organic Oat Bar 40g', last_count: 12, shelf_price: 3.5 }] }];
const card = { source_id: 'inv-1', supplier: 'Bio Living', department: 'Grocer', invoice_number: 'INV-1001', invoice_date: '2026-12-08', open: 3, lines };
const browser = await chromium.launch();
const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, locale: 'en-AU', timezoneId: 'Australia/Melbourne' });
const prod = [], errors = [];
await ctx.route('**/*', async route => {
  const req = route.request(), url = new URL(req.url());
  if (url.protocol === 'file:' || url.protocol === 'data:') return route.continue();
  if (url.pathname.endsWith('/retail-lines')) return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ owner: false, staff: ['Fern', 'Josh'], new_stock_mode: 'live', cards: [card] }) });
  if (url.pathname.includes('/functions/v1/')) return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ staff: ['Fern', 'Josh'], cards: [], recent: [], items: [], open: [], done_today: [] }) });
  if (/supabase\.(co|in)$/.test(url.hostname)) { prod.push(url.host); return route.abort(); }
  return route.fulfill({ status: 200, contentType: 'text/plain', body: '' });
});
const p = await ctx.newPage();
p.on('pageerror', e => errors.push(String(e)));
await p.goto('file://' + page_ + '#key=' + 'd'.repeat(48));
await p.waitForTimeout(800);
await p.evaluate(c => { RETAIL = { cards: [c], staff: ['Fern', 'Josh'], new_stock_mode: 'live' }; retailScreen(c.source_id); }, card);
const shot = async name => { await p.addStyleTag({ content: 'body{position:relative}#tabs{position:absolute!important}' }); await p.screenshot({ path: `${shots}/${name}.png`, fullPage: true }); };
await p.evaluate(() => openRetail(709, 'existing'));
await p.locator('input[name="retail-product"][value="5"]').check();
await shot('pack-1-pouch-filled');
await p.evaluate(() => openRetail(2002, 'new'));
await shot('pack-2-ctn16-priced-each');
await p.evaluate(() => openRetail(3001, 'existing'));
await p.locator('input[name="retail-product"][value="8"]').check();
await shot('pack-3-last-pack-no-cost-check');
await p.locator('#retail-units').fill('');
await browser.close();
console.log({ values_ok: true, prod, errors });
