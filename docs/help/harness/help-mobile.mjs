// Help chat mobile check (PR 89). Synthetic data only: scripts/mock-staff-server.mjs on 127.0.0.1, /help stubbed here.
//   node scripts/mock-staff-server.mjs 8781 &   then   node docs/help/harness/help-mobile.mjs [outdir]
import { createRequire } from 'node:module';
const { chromium } = createRequire(import.meta.url)('playwright');
const BASE = 'http://127.0.0.1:8781', KEY = 'd'.repeat(48), OUT = process.argv[2] || '/tmp/help-shots';
const results = []; const ok = (name, pass, info = '') => { results.push({ name, pass: !!pass, info }); console.log((pass ? 'PASS ' : 'FAIL ') + name + (info ? ' · ' + info : '')); };
const browser = await chromium.launch();
async function page(width, height, help = (req) => ({ status: 200, json: { ok: true, answer: 'Tap **Refresh** on Today.', offer_josh: false, summary: null, used: 1, cap: 60 } })) {
  const ctx = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 1, hasTouch: width < 900, isMobile: width < 600 });
  const p = await ctx.newPage(); p.reqs = []; p.helpBodies = []; p.dialogs = [];
  p.on('request', r => p.reqs.push(r.url()));
  p.on('dialog', d => { p.dialogs.push(d.message()); d.dismiss(); });
  await p.route('**/functions/v1/delivery-app/help', async (route) => { const b = JSON.parse(route.request().postData() || '{}'); p.helpBodies.push(b); const r = help(b); await route.fulfill({ status: r.status, json: r.json }); });
  // the synthetic server answers POST /notes with the notes list; answer it like the real server does
  await p.route('**/functions/v1/delivery-app/notes', r => r.request().method() === 'POST' ? r.fulfill({ status: 200, json: { ok: true, note: { id: 99 } } }) : r.fallback());
  await p.route('**/functions/v1/delivery-app/help/escalated', r => r.fulfill({ status: 200, json: { ok: true, marked: 1 } }));
  await p.route('**/functions/v1/delivery-app/help/access',r=>r.fulfill({status:200,json:{ok:true,until_ms:Date.now()+3600000}}));
  await p.addInitScript(()=>{Object.defineProperty(navigator,'platform',{value:'MacIntel'});Object.defineProperty(navigator,'maxTouchPoints',{value:5})});
  await p.goto(`${BASE}/#key=${KEY}`); await p.waitForTimeout(300);
  await p.goto(`${BASE}/index.html#help=on`); await p.waitForTimeout(1200);
  return p;
}
const overflow = (p) => p.evaluate(() => { const w = innerWidth; return [...document.querySelectorAll('#help-panel *, header *')].filter(e => e.offsetParent !== null && e.getBoundingClientRect().right > w + 1).map(e => e.id || e.className || e.tagName).slice(0, 5); });
const shot = (p, n) => p.screenshot({ path: `${OUT}/${n}.png` });
await fetch(BASE + '/__reset');

for (const [w, h] of [[320, 640], [375, 740], [820, 1180]]) {
  const p = await page(w, h);
  ok(`${w}: Help button shown with #help=on`, await p.locator('#help-btn').isVisible());
  const before = p.reqs.length;
  await p.locator('#help-btn').click(); await p.waitForTimeout(300);
  ok(`${w}: panel opens with quick guides`, await p.locator('#help-guides .quick-guides details').count() >= 3);
  const sums = p.locator('#help-guides summary');
  for (let i = 0; i < await sums.count(); i++) { if (await sums.nth(i).isVisible()) await sums.nth(i).click(); }
  await p.waitForTimeout(200);
  ok(`${w}: opening and expanding guides makes no requests`, p.reqs.length === before, `${p.reqs.length - before} requests`);
  const of = await overflow(p); ok(`${w}: nothing wider than the screen`, of.length === 0, of.join(','));
  const btnH = await p.evaluate(() => [...document.querySelectorAll('#help-panel button')].filter(b => b.offsetParent).map(b => b.getBoundingClientRect().height));
  ok(`${w}: panel buttons at least 32px tall`, btnH.every(x => x >= 32), btnH.join(','));
  await shot(p, `${w}-1-today-guides`);
  // Open wastage from Today through a guide link
  await p.evaluate(() => { document.querySelectorAll('#help-guides details').forEach(d => d.open = false); });
  const wasteBtn = p.locator('#help-guides button', { hasText: 'Open wastage' }).first();
  ok(`${w}: Today shows an Open wastage link`, await wasteBtn.count() > 0);
  if (await wasteBtn.count()) {
    await p.fill('#help-q', 'half typed question');
    await p.evaluate(() => { HELP.offer = true; HELP.summary = 'pending handoff'; });
    await wasteBtn.evaluate(b => b.closest('details').open = true); await wasteBtn.click(); await p.waitForTimeout(1200);
    ok(`${w}: Open wastage lands on Wastage and closes Help`, await p.locator('#waste-form').count() === 1 && await p.locator('#help-panel').isHidden());
    await p.locator('#help-btn').click(); await p.waitForTimeout(200);
    ok(`${w}: typed question and pending handoff kept`, await p.inputValue('#help-q') === 'half typed question' && await p.locator('#help-josh button').isVisible());
    await shot(p, `${w}-2-wastage-help-open`);
    await p.locator('#help-panel button', { hasText: 'Close' }).click();
  }
  await p.context().close();
}

// Draft preservation on a half-filled wastage entry + Send to Josh refusing to leave it
{
  const p = await page(375, 740, () => ({ status: 200, json: { ok: true, answer: 'I can’t change that. Tap Send to Josh.', offer_josh: true, summary: 'Leeks missing from wastage search', used: 2, cap: 60 } }));
  await p.locator('#tab-stock').click(); await p.waitForTimeout(600); await p.evaluate(() => wasteScreen()); await p.waitForTimeout(900);
  await p.fill('#waste-item', 'Rice'); await p.waitForTimeout(500); await p.fill('#waste-qty', '3');
  await p.locator('#help-btn').click(); await p.fill('#help-q', 'can you log this for me?'); await p.locator('#help-ask').click(); await p.waitForTimeout(400);
  ok('draft: Help request carried screen + no transcript beyond visible chat', p.helpBodies.at(-1).screen.includes('Wastage') && p.helpBodies.at(-1).messages.length === 1, p.helpBodies.at(-1).screen);
  await p.locator('#help-josh button').click(); await p.waitForTimeout(300);
  const keep = (await p.locator('#help-panel').textContent()) || '';
  ok('draft: Send to Josh stays put on a half-filled wastage entry (no dialog, says finish first)', p.dialogs.length === 0 && /Finish your task first/.test(keep), keep.slice(-120));
  ok('draft: wastage entry kept', await p.inputValue('#waste-qty') === '3' && await p.locator('#waste-form').count() === 1);
  await p.locator('#help-panel button', { hasText: 'Close' }).click().catch(() => {});
  ok('draft: wastage fields still intact after closing Help', await p.inputValue('#waste-item') === 'Rice');
  await shot(p, '375-3-wastage-draft-kept');
  await p.context().close();
}

// Lost wastage reply: Help sees the warning; guides narrow to "Did my wastage save?"
{
  await fetch(BASE + '/__reset'); await fetch(BASE + '/__mode?waste=lost');
  const p = await page(375, 740);
  await p.locator('#tab-stock').click(); await p.waitForTimeout(600); await p.evaluate(() => wasteScreen()); await p.waitForTimeout(900);
  await p.fill('#waste-item', 'Rice'); await p.waitForTimeout(700);
  await p.locator('#waste-results button').first().click().catch(() => {}); await p.waitForTimeout(500);
  await p.fill('#waste-qty', '2');
  for (const [s, v] of [['#waste-why', 1], ['#waste-who', 1], ['#waste-square', 1]]) await p.evaluate(([s, v]) => { const e = document.querySelector(s); if (e && e.options.length > v) { e.selectedIndex = v; e.dispatchEvent(new Event('change', { bubbles: true })); } }, [s, v]);
  await p.locator('#waste-save').click(); await p.waitForTimeout(1200);
  const status = (await p.locator('#waste-status').textContent().catch(() => '')) || '';
  ok('lost reply: app shows Retry save', /Retry save/.test(status + await p.locator('#waste-save').textContent()), status);
  await p.locator('#help-btn').click(); await p.waitForTimeout(200);
  const topics = await p.locator('#help-guides summary').allTextContents();
  ok('lost reply: guides show only "Did my wastage save?"', topics[0] === 'Did my wastage save?' && !topics.includes('How do I log wastage?'), topics.join(' | '));
  const before = p.helpBodies.length;
  await p.fill('#help-q', 'did it save?'); await p.locator('#help-ask').click(); await p.waitForTimeout(300);
  const reply = (await p.locator('#help-panel').textContent()) || '';
  ok('lost reply: answered on the device from the fixed recovery steps (no model call)', p.helpBodies.length === before && /Retry save/.test(reply) && !/new entry|log it again/i.test(reply.replace(/never start a new entry|don.t log it again/ig, '')), reply.slice(-200));
  const posts = (await (await fetch(BASE + '/__log')).json()).filter(x => x.path === '/wastage').length;
  ok('lost reply: Help made no wastage request', posts === 1, `${posts} wastage posts`);
  await shot(p, '375-4-lost-reply-help');
  await p.context().close();
}

// Help unavailable / off / cap: message shown, question kept, Send to Josh offered
for (const [code, status] of [['help_off', 503], ['help_cap', 429], ['help_unavailable', 502]]) {
  const p = await page(375, 740, () => ({ status, json: { ok: false, code, error: code === 'help_cap' ? 'Help is resting until tomorrow. Use Ask Josh on Today.' : 'Help isn’t available right now. Try again in a minute, or use Ask Josh on Today.' } }));
  await p.locator('#help-btn').click(); await p.fill('#help-q', 'where is the calendar?'); await p.locator('#help-ask').click(); await p.waitForTimeout(400);
  ok(`${code}: message shown, question kept, Send to Josh offered`, await p.locator('#help-log .hm.err').isVisible() && await p.inputValue('#help-q') === 'where is the calendar?' && await p.locator('#help-josh button').isVisible() && await p.locator('#help-log .hm.me').count() === 0);
  if (code === 'help_off') await shot(p, '375-5-help-unavailable');
  await p.context().close();
}
{ // network down
  const p = await page(375, 740); await p.unroute('**/functions/v1/delivery-app/help'); await p.route('**/functions/v1/delivery-app/help', r => r.abort('internetdisconnected'));
  await p.locator('#help-btn').click(); await p.fill('#help-q', 'x?'); await p.locator('#help-ask').click(); await p.waitForTimeout(400);
  ok('offline: says no reply / check connection, keeps the question', /No reply|connection/i.test(await p.locator('#help-log .hm.err').textContent()) && await p.inputValue('#help-q') === 'x?');
  await p.context().close();
}

// Send to Josh from Today: editable summary + screen only, within 280 with prefix, says who sees it; escalation after save
{
  const long = 'S'.repeat(400);
  const p = await page(375, 740, () => ({ status: 200, json: { ok: true, answer: 'Josh needs to check this.', offer_josh: true, summary: long.slice(0, 200), used: 3, cap: 60 } }));
  await p.locator('#help-btn').click(); await p.fill('#help-q', 'secret transcript words'); await p.locator('#help-ask').click(); await p.waitForTimeout(300);
  await p.locator('#help-josh button').click(); await p.waitForTimeout(500);
  const body = await p.inputValue('#nf-body').catch(() => '');
  const page_ = await p.locator('#app').textContent();
  ok('handoff: Ask Josh form opens with the summary and screen', body.startsWith('SSSS') && /from Help, on Today/.test(body), body.slice(-40));
  ok('handoff: no transcript in the note', !body.includes('secret transcript words'));
  ok('handoff: total with "Ask Josh: " is within 280', [...('Ask Josh: ' + body)].length <= 280, String([...('Ask Josh: ' + body)].length));
  ok('handoff: form says only the words are sent and who sees it', /only the words below are sent/.test(page_) && /shared with staff on Today and listed in Josh’s inbox/.test(page_));
  await shot(p, '375-6-send-to-josh-form');
  const before = p.reqs.filter(u => u.endsWith('/help/escalated')).length;
  await p.locator('#app .grid button.big').first().click(); await p.waitForTimeout(800);
  ok('handoff: escalation recorded only after the note saved', p.reqs.filter(u => u.endsWith('/help/escalated')).length === before + 1);
  await p.locator('#help-btn').click(); await p.waitForTimeout(200);
  ok('handoff: chat starts fresh after the question went to Josh', await p.locator('#help-log .hm').count() === 0);
  await p.context().close();
}

// Shared iPad: 10 minutes idle starts a fresh chat; reload clears it; never in localStorage
{
  const p = await page(820, 1180);
  await p.locator('#help-btn').click(); await p.fill('#help-q', 'first person question'); await p.locator('#help-ask').click(); await p.waitForTimeout(300);
  const stored = await p.evaluate(() => JSON.stringify(localStorage));
  ok('shared iPad: chat never written to localStorage', !stored.includes('first person question'));
  await p.locator('#help-panel button', { hasText: 'Close' }).click();
  await p.evaluate(() => { HELP.at = Date.now() - 11 * 60 * 1000; });
  await p.locator('#help-btn').click(); await p.waitForTimeout(200);
  ok('shared iPad: after 10 minutes the next person sees an empty chat', await p.locator('#help-log .hm').count() === 0);
  await p.fill('#help-q', 'again'); await p.locator('#help-ask').click(); await p.waitForTimeout(300);
  await p.reload(); await p.waitForTimeout(1000); await p.locator('#help-btn').click();
  ok('shared iPad: reload starts empty', await p.locator('#help-log .hm').count() === 0);
  await p.goto(`${BASE}/#help=off`); await p.reload(); await p.waitForTimeout(800);
  ok('flag: #help=off hides the button', await p.locator('#help-btn').isHidden());
  await p.context().close();
}

// Low stock: Stock tab guides lead with Running low / storeroom
{
  const p = await page(375, 740);
  await p.locator('#tab-find').click(); await p.waitForTimeout(500); await p.locator('#tab-stock').click(); await p.waitForTimeout(700);
  await p.locator('#help-btn').click(); await p.waitForTimeout(200);
  const all = await p.locator('#help-guides').textContent();
  ok('low stock: storeroom check guidance available on Stock', /Check the storeroom/.test(all));
  await p.context().close();
}

const out = results.filter(r => !r.pass);
console.log(`\n${results.length - out.length}/${results.length} passed`);
await browser.close();
process.exit(out.length ? 1 : 0);
