#!/usr/bin/env node
// Poppie's Owner in a real browser, against the local stand-in server. Needs Playwright.
//   node --experimental-strip-types scripts/smoke-owner.mjs            OWNER_DB=<local database> also saves every action through the real SQL
import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import { serve, dbRpc, psql, OWNER, DEVICE } from './owner-local.mjs';
const { chromium } = createRequire(process.env.PLAYWRIGHT_FROM ?? '/')('playwright');
const DB = process.env.OWNER_DB, browser = await chromium.launch(), results = [];
const VIEWS = ['home', 'requests', 'deliveries', 'deliveries/standing', 'deliveries/shop', 'email', 'today', 'team', 'performance', 'department/Cafe', 'department/Grocer', 'department/Gift%20%26%20Garden', 'settings', 'settings/staff', 'settings/jobs', 'settings/schedules', 'settings/music', 'settings/access', 'more'];

async function check(name, fn, { width = 390, rpc, key = OWNER, storage = {} } = {}) {
  if (process.env.ONLY && !name.includes(process.env.ONLY)) return;
  const s = await serve(rpc ? { rpc } : {}), c = await browser.newContext({ viewport: { width, height: width > 800 ? 900 : 800 }, hasTouch: width < 800 }), p = await c.newPage(), errors = [];
  p.setDefaultTimeout(6000); p.on('pageerror', (e) => errors.push(e.message)); p.on('console', (m) => m.type() === 'error' && !/Failed to load resource/.test(m.text()) && errors.push(m.text()));
  await c.addInitScript(([k, more]) => { if (sessionStorage.getItem('set')) return; sessionStorage.setItem('set', 1); if (k) localStorage.setItem('pd_owner', k); for (const [a, b] of Object.entries(more)) localStorage.setItem(a, b); }, [key, storage]);
  const see = (v) => p.evaluate((h) => { location.hash = h; }, v).then(() => p.waitForFunction(() => !document.querySelector('#main .load')));
  // the page is hidden and shown again, the way a phone or another tab does it
  const vis = (hidden) => p.evaluate((h) => { Object.defineProperty(document, 'hidden', { configurable: true, get: () => h }); document.dispatchEvent(new Event('visibilitychange')); }, hidden);
  try { await p.goto(s.url); await fn({ p, s, c, see, vis, text: () => p.locator('body').innerText() }); assert.deepEqual(errors, []); results.push([true, name]); }
  catch (e) { results.push([false, name, e.message.split('\n').slice(0, 6).join('\n     ')]); }
  await c.close(); await s.close();
}
const ready = (p) => p.waitForSelector('#shell:not([hidden]) .count');
const dlg = (p) => p.locator('#dlg');
const save = async (p, label) => { await dlg(p).getByRole('button', { name: label, exact: true }).click(); };
const saved = (p) => p.waitForSelector('#dlg:not([open])', { state: 'attached' });
const inert = (p) => p.evaluate(() => ({ dialog: document.getElementById('dlg').open, shell: !document.getElementById('shell').hidden, seen: document.body.innerText, reach: [...document.querySelectorAll('button,a,input,textarea,select')].filter((e) => e.checkVisibility()).map((e) => e.innerText) }));

const jobs = [];
for (const width of [320, 390, 1280]) jobs.push(() => check(`every screen fits at ${width}, big enough to tap`, async ({ p, see }) => {
  await ready(p);
  for (const v of VIEWS) { await see(v); const m = await p.evaluate(() => ({ over: document.documentElement.scrollWidth - innerWidth, small: [...document.querySelectorAll('button,.seg a,#nav a')].filter((e) => e.checkVisibility() && e.getBoundingClientRect().height < 43.5).map((e) => e.innerText), cut: [...document.querySelectorAll('.btn,.pill,th,td')].filter((e) => e.checkVisibility() && (e.scrollWidth > e.clientWidth + 1 || e.getBoundingClientRect().right > innerWidth)).map((e) => e.innerText), bad: /undefined|NaN|\[object|null\b|didn’t make sense/.test(document.body.innerText) })); assert.deepEqual({ v, ...m }, { v, over: 0, small: [], cut: [], bad: false }); }
}, { width }));
jobs.push(() => check('a staff iPad, a device key, or no key sees nothing', async ({ p, s }) => {
  await p.getByText('Paste your set-up link').waitFor(); assert.equal(s.log.length, 0);
  await p.fill('#paste', 'x#key=' + DEVICE); await p.click('#link button'); assert.match(await p.innerText('#link-msg'), /isn’t your owner link/);
  await p.fill('#paste', 'https://x/#owner=' + DEVICE); await p.click('#link button'); await p.getByText('doesn’t give owner access').waitFor(); assert.equal(await p.evaluate(() => localStorage.getItem('pd_owner')), null); assert.deepEqual(s.log.map((l) => l.path), ['/who']);
  await p.fill('#paste', 'https://x/#owner=' + OWNER); await p.click('#link button'); await ready(p);
}, { key: null }));
jobs.push(() => check('a shared Home iPad is refused, even with an owner key left on it', async ({ p, s }) => { await p.getByText('shared staff iPad').waitFor(); assert.equal(s.log.length, 0); assert.equal(await p.locator('#paste').count(), 0); }, { storage: { staff_home: '{"id":"x"}' } }));
for (const [panel, view, title] of [['decisions', 'home', 'Needs you'], ['requests', 'requests', 'Both lists'], ['deliveries', 'deliveries', 'Next 14 days'], ['email', 'email', 'To look at'], ['today', 'today', 'Staff questions'], ['team', 'team', 'Finished shifts'], ['performance', 'performance', 'Sales ex GST'], ['settings', 'settings', 'Staff iPads']])
  jobs.push(() => check(`${panel} failing leaves the rest working, and Try again brings it back`, async ({ p, s, see }) => {
    s.before = async (path) => path === '/' + panel ? [503, {}] : null; await p.reload(); await p.waitForSelector('#shell:not([hidden])');
    await see(view); const card = p.locator('.card', { hasText: title }).first(); await card.getByText('Couldn’t load this').waitFor(); assert.ok(!/\$0|\b0 /.test(await card.innerText()));
    for (const v of ['home', 'requests', 'deliveries', 'email', 'today', 'team', 'performance', 'settings']) { await see(v); const n = await p.locator('.card[data-panel]').evaluateAll((l) => l.map((e) => [e.dataset.panel, e.innerText.includes('Couldn’t load this')])); for (const [x, failed] of n) assert.equal(failed, x === panel, `${v}: ${x}`); }
    await see(view); await card.getByText('Couldn’t load this').waitFor(); s.before = async () => null; await card.getByRole('button', { name: 'Try again' }).click(); await p.waitForFunction((t) => ![...document.querySelectorAll('.card')].find((e) => e.innerText.startsWith(t)).innerText.includes('Couldn’t load'), title);
  }));
jobs.push(() => check('a refresh that fails keeps the old answer and says how old', async ({ p, s, see }) => { await ready(p); await see('performance'); s.before = async () => [503, {}]; await p.getByRole('button', { name: 'Refresh' }).click(); await p.getByText('Couldn’t refresh. This is from today').first().waitFor(); }));
jobs.push(() => check('access removed: screen, form and memory are cleared, and a late answer stays out', async ({ p, s, see }) => {
  await ready(p); await see('today'); await p.getByRole('button', { name: 'Answer' }).first().click(); await p.fill('textarea', 'half typed');
  await p.evaluate(() => { document.getElementById('dlg').close(); }); s.owner = 'f'.repeat(48); s.before = async (path) => { if (path === '/today') await new Promise((r) => setTimeout(r, 700)); };
  await p.getByRole('button', { name: 'Refresh' }).click(); await p.evaluate(() => { location.hash = 'settings'; }); await p.getByText('doesn’t have owner access any more').waitFor(); await p.waitForTimeout(900);
  const left = await p.evaluate(() => [document.body.innerHTML.replace(/<script>[\s\S]*?<\/script>/g, ''), JSON.stringify([P, D, KEY])]); assert.ok(!/Fern|half typed|Pass bench|Sourdough/.test(left[0])); assert.equal(left[1], '[{},null,null]');
}));
jobs.push(() => check('key removed in another tab clears this one', async ({ p, c, s }) => { await ready(p); const q = await c.newPage(); await q.goto(s.url.replace('owner/', 'owner/manifest.webmanifest')); await q.evaluate(() => localStorage.removeItem('pd_owner')); await p.getByText('Paste your set-up link').waitFor(); assert.ok(!/questions/.test(await p.innerText('body'))); }));
jobs.push(() => check('hidden, then back with the check pending or offline: nothing shows or works, and Try again does, with a form open', async ({ p, s, see, vis }) => {
  await ready(p); await see('today'); await p.getByRole('button', { name: 'Answer' }).first().click(); await p.fill('textarea', 'Yes, half price');
  const quiet = async (label, reach) => { const i = await inert(p); assert.deepEqual([i.dialog, i.shell, i.reach], [false, false, reach], label); assert.ok(!/pears|Fern|half price/.test(i.seen), label); };
  await vis(true); await quiet('hidden', []);
  let free; const held = new Promise((r) => { free = r; }); s.before = async (path) => path === '/who' ? held.then(() => 'drop') : null;
  await vis(false); await p.getByText('Checking owner access').waitFor(); await quiet('pending', []); await p.keyboard.press('Tab'); await p.keyboard.press('Enter'); assert.equal(s.log.filter((l) => l.path === '/act').length, 0);
  free(); await p.getByText('Can’t check owner access').waitFor(); await quiet('offline', ['Try again']);
  s.before = async () => 'drop'; await p.getByRole('button', { name: 'Try again' }).tap(); await p.getByText('Can’t check owner access').waitFor(); await quiet('still offline', ['Try again']);
  await vis(true); await vis(false); await p.getByText('Can’t check owner access').waitFor(); await quiet('hidden and back while failing', ['Try again']);
  s.before = async () => null; await p.getByRole('button', { name: 'Try again' }).tap(); await p.waitForSelector('#dlg[open]'); assert.equal(await p.inputValue('textarea'), 'Yes, half price');
  await vis(true); s.owner = 'f'.repeat(48); await vis(false); await p.getByText('doesn’t have owner access any more').waitFor(); assert.equal((await inert(p)).dialog, false);
}));
jobs.push(() => check('left open for five minutes: checked again, and covered if there’s no answer', async ({ p, s }) => {
  await p.clock.install(); await p.reload(); await ready(p); s.before = async (path) => path === '/who' ? 'drop' : null; await p.clock.fastForward(4 * 60e3); assert.equal((await inert(p)).shell, true);
  await p.clock.fastForward(2 * 60e3); await p.getByText('Can’t check owner access').waitFor(); assert.equal((await inert(p)).shell, false); s.before = async () => null; await p.getByRole('button', { name: 'Try again' }).click(); await ready(p);
}));
jobs.push(() => check('Back button after leaving shows nothing old', async ({ p, s }) => { await ready(p); s.before = async (path) => path === '/who' ? new Promise((r) => setTimeout(r, 600)) : null; await p.goto(s.url + 'manifest.webmanifest'); await p.goBack(); assert.ok(!/questions/.test(await p.innerText('body'))); await ready(p); }));
jobs.push(() => check('someone changed it first: nothing saved, and the screen catches up', async ({ p, s, see }) => {
  await ready(p); await see('requests/shop'); await p.getByRole('button', { name: 'Received' }).first().click(); s.before = async (path) => path === '/act' ? [409, { ok: false, code: 'changed', error: 'This changed since you opened it.' }] : null; const n = s.log.filter((l) => l.path === '/requests').length;
  await save(p, 'Save'); await dlg(p).getByText('This changed since you opened it').waitFor(); assert.deepEqual(await dlg(p).getByRole('button').allInnerTexts(), ['Close']); await save(p, 'Close'); assert.equal(s.log.filter((l) => l.path === '/requests').length, n + 1);
}));
jobs.push(() => check('the answer gets lost: the same save is sent again, once', async ({ p, s, see }) => {
  await ready(p); await see('settings/staff'); await p.getByRole('button', { name: 'Add a name' }).click(); await p.fill('#dlg input', 'Zed'); await save(p, 'Next'); s.before = async (path) => path === '/act' ? 'lose' : null;
  await save(p, 'Add'); await dlg(p).getByText('may or may not have saved').waitFor(); s.before = async () => null; await save(p, 'Try again'); await saved(p); await p.getByText('Zed', { exact: true }).waitFor();
  const a = s.log.filter((l) => l.path === '/act'); assert.ok(a.length > 1); assert.equal(new Set(a.map((l) => l.body.op_id)).size, 1);   // the browser itself may resend a cut connection too
  assert.equal(await p.getByText('Zed', { exact: true }).count(), 1);
}));
jobs.push(() => check('names and notes can’t run as code, and only the owner key is sent', async ({ p, s, see }) => {
  await ready(p); const bad = '<img src=x onerror=window.HIT=1>'; s.before = async (path) => path === '/requests' ? [200, { ok: true, as_of: new Date().toISOString(), kitchen: [], shop: [{ id: 1, name: bad, qty_hint: bad, department: bad, supplier: bad, note: bad, requested_by: bad, requested_at: new Date().toISOString(), status: 'open' }] }] : null;
  await see('requests'); await p.getByRole('button', { name: 'Refresh' }).click(); await p.getByText('onerror').first().waitFor(); await p.getByRole('button', { name: 'Received' }).click(); await p.waitForTimeout(100); assert.equal(await p.evaluate(() => window.HIT), undefined);
  for (const l of s.log) { assert.equal(l.headers['x-owner-key'], OWNER); assert.ok(!l.headers['x-device-key'] && !l.headers.cookie); } assert.deepEqual(await p.evaluate(() => Object.keys(localStorage)), ['pd_owner']);
}));
jobs.push(() => check('Remove owner access from this device', async ({ p, see }) => { await ready(p); await see('settings/access'); await p.getByRole('button', { name: 'Remove owner access' }).click(); await save(p, 'Remove'); await p.getByText('was removed from this device').waitFor(); assert.equal(await p.evaluate(() => localStorage.getItem('pd_owner')), null); }));

jobs.push(() => check('a supplier with a similar name stays on the list', async ({ p, see }) => { await ready(p); await see('deliveries/shop'); await p.locator('.row', { hasText: 'Baker South' }).getByText('Similar name to Baker').waitFor(); assert.equal(await p.locator('.row', { hasText: 'Gumtree Dairy' }).count(), 0); }));
jobs.push(() => check('an owner link in the staff app does nothing on a staff device', async ({ p, s }) => {
  await p.evaluate((k) => { localStorage.clear(); localStorage.setItem('pd_key', k); }, DEVICE); await p.goto(s.url.replace('owner/', '#josh=prices')); await p.getByText('Notes for next shift').first().waitFor(); await p.waitForTimeout(500);
  assert.equal(await p.locator('#tab-josh').isVisible(), false); assert.equal(await p.getByText('Price decisions').count(), 0); assert.equal(await p.evaluate(() => location.hash), '');
}));
// ---- every action, from the button to the stored row
const pressIn = (p, rowText, button) => p.locator('.row', { hasText: rowText }).filter({ has: p.getByRole('button', { name: button, exact: true }) }).first().getByRole('button', { name: button, exact: true }).click();
const actions = async ({ p, see }) => {
  await ready(p);
  const go = async (view, row, button, ...rest) => { await see(view); await (row ? pressIn(p, row, button) : p.getByRole('button', { name: button, exact: true }).click()); for (const r of rest) typeof r === 'function' ? await r() : await save(p, r); await saved(p); };
  await go('requests/shop', 'Rolled oats', 'Mark on order', 'Save'); await go('requests/shop', 'Terracotta', 'Not needed', 'Not needed');
  await go('requests/kitchen', 'Oat milk', 'Mark ordered', 'Save'); await go('requests/kitchen', 'Baking paper', 'Put back on the list', 'Save');
  await go('today', 'bruised pears', 'Answer', () => p.fill('#dlg textarea', 'Yes, half price'), 'Next', 'Leave answer'); await p.getByText('Josh to Fern: Yes, half price').waitFor();
  await go('today', 'Coolroom door', 'Mark done', 'Mark done'); await go('today', 'Strawberries', 'Void', 'Void'); await go('email', 'Holiday delivery times', 'Mark looked at', 'Mark looked at');
  await go('settings/jobs', null, 'Add a repeating job', () => p.fill('#dlg textarea', 'Test the smoke alarm'), () => dlg(p).getByRole('checkbox', { name: 'Mon' }).check(), 'Next', 'Add'); await p.getByText('Test the smoke alarm').waitFor(); await go('settings/jobs', 'Water the front pots', 'Stop', 'Stop');
  await go('settings/schedules', 'Baker South', 'Change', () => p.fill('#dlg input[type=time]', '13:30'), 'Next', 'Save'); await p.locator('.row', { hasText: 'Baker South' }).getByText('by 13:30').waitFor();
  await go('settings', 'Pass bench', 'Change', () => p.fill('#dlg input[name=name]', 'Kitchen bench'), 'Next', 'Save'); await go('settings', 'Kitchen bench', 'Lock', 'Lock'); await go('settings', 'Shop counter', 'Turn off', 'Turn off');
  await go('settings/staff', 'Sam', 'Remove', 'Remove'); await go('settings/music', null, 'Choose', () => p.fill('#dlg input', 'Morning mix'), 'Next', 'Save'); await p.getByText('Morning mix').waitFor();
};
jobs.push(() => check('all 12 kinds of change, on a phone', actions));
jobs.push(() => check('all 12 kinds of change, on a desktop', actions, { width: 1280 }));
if (DB) jobs.push(() => check('all 12 kinds of change, saved by the real SQL', async (x) => {
  await actions(x); const q = (s) => psql(DB, s);
  assert.equal(await q("select string_agg(distinct action, ',' order by action) from owner_home_ops"), 'device,job_add,job_stop,kitchen_request,mail_seen,note_done,playlist,question,schedule,shop_request,staff,waste');
  assert.equal(await q("select string_agg(coalesce(free_text,'')||':'||status, ',' order by id) from order_requests"), 'Lemons:open,Rolled oats 1 kg:on_order,Terracotta pot 20 cm:cancelled');
  assert.equal(await q("select string_agg(item||':'||status||':'||changed_by, ',' order by id) from kitchen.requests"), 'Lemon:open:Alex,Oat milk:ordered:Josh,Baking paper:open:Josh');
  assert.equal(await q("select string_agg(name||':'||(locked_at is not null)||':'||(revoked_at is not null)||':'||(buyer_until is null), ',' order by name) from kitchen.devices"), 'Kitchen bench:true:false:true,Shop counter:false:true:true');
  assert.equal(await q("select value from app_config where key='delivery_staff_names'"), 'Fern,Rach,Josh'); assert.equal(await q("select cutoff_local::text||array_to_string(delivery_days,',') from supplier_schedules where supplier_label='Baker South'"), '13:30:00Tue');
  assert.equal(await q("select string_agg(item||':'||coalesce(decision,'-'), ',' order by item) from staff_waste.entries"), 'Sourdough loaf:-,Strawberries:Void'); assert.equal(await q("select seen_by from kitchen.mail where message_id='e0000001'"), 'Josh');
  for (const v of VIEWS) { await x.see(v); assert.ok(!/undefined|NaN|didn’t make sense|Couldn’t load/.test(await x.p.locator('#main').innerText()), v); }
}, { rpc: dbRpc(DB) }));

const run = async () => { while (jobs.length) await jobs.shift()(); };
await Promise.all([run(), run(), run()]);
await browser.close();
for (const [ok, name, why] of results) console.log(`${ok ? 'pass' : 'FAIL'}: ${name}${why ? '\n     ' + why : ''}`);
const bad = results.filter((r) => !r[0]).length; console.log(`${results.length - bad} of ${results.length} passed`); process.exit(bad ? 1 : 0);
