#!/usr/bin/env node
// Browser smoke for the Calendar (v35, 6 Dec 2026), end to end against a DISPOSABLE local PostgreSQL: real Chromium at
// iPad landscape (1180x820, touch) with index.html from this repo; /calendar and /notes requests run through the real
// Edge route code (calendar.ts, notes.ts) and the real database functions (migrations 20261207/08/09 + 20261213) in a
// fresh local database. Other app requests get empty synthetic replies; any Supabase host is refused and fails the run.
// The page clock and the database "now" are fixed at Tue 8 Dec 2026 9:15am Melbourne. Synthetic notes and items only.
//   PGHOST=/tmp PGPORT=54329 PGUSER=postgres node --experimental-strip-types scripts/smoke-calendar.mjs [screenshot-dir]
import { createRequire } from 'node:module';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { calendarRoute } from '../supabase/functions/delivery-app/calendar.ts';
import { noteRoute } from '../supabase/functions/delivery-app/notes.ts';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const page_ = fileURLToPath(new URL('../index.html', import.meta.url));
const dbdir = fileURLToPath(new URL('../db/', import.meta.url));
const shots = process.argv[2];
if (!/^(\/tmp|localhost|127\.0\.0\.1)$/.test(process.env.PGHOST || '')) { console.error('Set PGHOST to a local disposable server (/tmp or localhost).'); process.exit(2); }

const DB = 'poppies_cal_smoke', NOW = '2026-12-07T22:15:00Z';   // Tue 8 Dec 2026 9:15am Melbourne (AEDT)
const SUN = '2026-12-06T00:30:00Z';                              // seeded on Sun 6 Dec
const psql = (sql, db = DB) => execFileSync('psql', ['-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1', '-d', db, '-c', sql], { encoding: 'utf8' }).trim();
const psqlFile = (f, one = true) => execFileSync('psql', ['-X', '-q', '-v', 'ON_ERROR_STOP=1', ...(one ? ['-1'] : []), '-d', DB, '-f', dbdir + f], { encoding: 'utf8' });
execFileSync('dropdb', ['--if-exists', DB]); execFileSync('createdb', [DB]);
psqlFile('tests/local/ordering_base.sql', false);
for (const f of ['migrations/20261130_ordering_v1_01.sql']) psqlFile(f);
psql(`create schema storage; create table storage.buckets (id text primary key, name text not null, public boolean default false, file_size_limit bigint, allowed_mime_types text[])`);
for (const f of ['20261207_shift_notes', '20261208_shift_notes_use_soon_item', '20261209_shift_notes_use_soon_optional_text', '20261213_calendar_notes', '20261215_calendar_shift_notes']) psqlFile(`migrations/${f}.sql`);

// literal for a named argument
const lit = (k, v) => v === null || v === undefined ? 'null' : Array.isArray(v) ? `array[${v.map(Number).join(',')}]::smallint[]`
  : typeof v === 'number' || typeof v === 'boolean' ? String(v) : `'${String(v).replace(/'/g, "''")}'`;
const NOW_FNS = /^(shift_notes_list|shift_note_add|shift_note_done|shift_note_pin|shift_notes_history|calendar_range|calendar_note_add|calendar_note_mark|calendar_note_stop)$/;
let clock = NOW;
const rpc = async (fn, args) => {
  const a = { ...args }; if (NOW_FNS.test(fn)) a.p_now = clock;
  try {
    const out = psql(`select ${fn}(${Object.entries(a).map(([k, v]) => `${k} => ${lit(k, v)}${k === 'p_now' ? '::timestamptz' : ''}`).join(', ')})`);
    return { data: out ? JSON.parse(out) : null, error: null };
  } catch (e) { return { data: null, error: { message: String(e.message).split('\n')[0] } }; }
};
const STAFF = ['Fern', 'Rach', 'Hen', 'George', 'Talia', 'Greta', 'Deb'];
const staff = async () => STAFF;
const store = { upload: async () => ({ error: null }), sign: async () => ({}) };

// seed (as staff would, through the same functions, on Sun 6 Dec) ------------------------------------------------------
psql(`update app_config set value = '${STAFF.join(',')}' where key = 'delivery_staff_names'`);
psql(`insert into suppliers (name) values ('PFD'), ('Riverina'), ('Dench'), ('Noisette'), ('Zeally Bay'), ('Harvey''s'), ('Schulz'), ('La Madre'), ('Istra'), ('Biodynamic');
  insert into supplier_schedules (supplier_key, supplier_label, delivery_days) values ('pfd', 'PFD', '{Tue}'), ('riverina', 'Riverina', '{Tue,Thu,Sat}'),
   ('dench', 'Dench', '{Fri}'), ('noisette', 'Noisette', '{Fri,Sat,Sun}'), ('zeally', 'Zeally Bay', '{Mon,Wed,Fri,Sat,Sun}'), ('harvey', 'Harvey''s', '{Mon,Tue,Wed,Thu,Fri}'),
   ('schulz', 'Schulz', '{Wed}'), ('la madre', 'La Madre', '{Wed}'), ('istra', 'Istra', '{Fri}'), ('biodynamic produce', 'Biodynamic (fruit & veg)', '{Mon,Thu}');
  insert into stock_items (name, department) values ('Ricotta Paesanella 1kg (synthetic)', 'Cafe'), ('Milk Bio 2L (synthetic)', 'Cafe'), ('Yoghurt Greek 1kg (synthetic)', 'Cafe'),
   ('Pesto basil 500g (synthetic)', 'Cafe'), ('Brie wheel (synthetic)', 'Grocer'), ('Smoked salmon 200g (synthetic)', 'Cafe'), ('Cream 2L (synthetic)', 'Cafe')`);
const item = (n) => Number(psql(`select id from stock_items where name like '${n}%'`));
clock = SUN;
const uuid = () => crypto.randomUUID();
const addNote = (o) => rpc('shift_note_add', { p_op_id: uuid(), p_kind: 'use_soon', p_department: 'Cafe', p_body: '', p_use_by: null, p_stock_item_id: null,
  p_item_text: null, p_qty: null, p_photo_path: null, p_by: 'Fern', p_owner: false, ...o });
const addCal = (o) => rpc('calendar_note_add', { p_op_id: uuid(), p_kind: 'delivery', p_department: null, p_supplier: null, p_body: '', p_repeat: 'once',
  p_weekdays: null, p_start: null, p_end: null, p_by: 'Fern', p_owner: false, ...o });
await addNote({ p_use_by: '2026-12-07', p_stock_item_id: item('Smoked salmon'), p_qty: 1, p_by: 'Rach' });
await addNote({ p_use_by: '2026-12-08', p_stock_item_id: item('Ricotta'), p_qty: 2, p_body: 'Top shelf of the café fridge' });
await addNote({ p_use_by: '2026-12-09', p_stock_item_id: item('Milk Bio'), p_qty: 6 });
await addNote({ p_use_by: '2026-12-10', p_stock_item_id: item('Yoghurt'), p_qty: 3, p_by: 'Hen' });
await addNote({ p_use_by: '2026-12-14', p_stock_item_id: item('Pesto'), p_qty: 4 });
await addNote({ p_use_by: '2026-12-17', p_stock_item_id: item('Brie'), p_qty: 2, p_department: 'Grocer', p_by: 'Talia' });
await addNote({ p_kind: 'heads_up', p_department: 'Cafe', p_body: 'Coffee machine group 2 dripping, tech booked for Tuesday', p_by: 'Rach' });
await addNote({ p_kind: 'unfinished', p_department: 'Grocer', p_body: 'Half the spice shelf re-priced, bottom two rows to do', p_by: 'Hen' });
await addCal({ p_department: 'Cafe', p_supplier: 'PFD', p_body: 'Check the PFD order against the sheet before signing', p_repeat: 'weekly', p_weekdays: [2], p_start: '2026-12-06' });
await addCal({ p_department: 'Cafe', p_supplier: 'Dench', p_body: 'Wedding order: 40 sourdough rolls, collect at 2pm', p_start: '2026-12-08', p_by: 'Josh', p_owner: true });
await addCal({ p_department: 'Cafe', p_supplier: 'Noisette', p_body: 'Count the croissants, they were short last Sunday', p_repeat: 'weekly', p_weekdays: [7], p_start: '2026-12-06', p_by: 'Josh', p_owner: true });
await addCal({ p_department: 'Gift Store', p_body: 'Christmas hampers arriving, clear the back table', p_start: '2026-12-11', p_by: 'Greta' });
await addCal({ p_kind: 'delivery', p_body: 'Last day to order Christmas hams', p_start: '2026-12-18', p_by: 'Josh', p_owner: true });
await addCal({ p_kind: 'reminder', p_department: 'Garden', p_body: 'Water the hanging baskets', p_repeat: 'fortnightly', p_weekdays: [1], p_start: '2026-12-07', p_by: 'Deb' });
clock = NOW;

const LINES = [
  { line_no: 1, description: 'RICOTTA PAESANELLA 1KG', qty: 2, unit: 'EA', department: 'Cafe', status: 'booked', stock_item_id: item('Ricotta'), stock_name: 'Ricotta Paesanella 1kg (synthetic)' },
  { line_no: 2, description: 'CREAM PURA 2L', qty: 4, unit: 'EA', department: 'Cafe', status: 'booked', stock_item_id: item('Cream'), stock_name: 'Cream 2L (synthetic)' },
  { line_no: 3, description: 'FLOUR PLAIN 12.5KG', qty: 1, unit: 'BAG', department: 'Cafe', status: 'not_booked', stock_item_id: null, stock_name: null },
  { line_no: 4, description: 'HALOUMI 1KG', qty: 2, unit: 'EA', department: 'Cafe', status: 'not_booked', stock_item_id: null, stock_name: null },
];
const st = { offPage: { production: [], other: [] }, posts: [] };
async function deliveryApp(method, path, query, body, owner) {
  const read = async () => body;
  if (path === '/calendar' || path.startsWith('/calendar/')) { if (method === 'POST') st.posts.push({ path, body }); const r = await calendarRoute(rpc, method, path, new URLSearchParams(query), read, staff, owner); return [r.status, r.body]; }
  if (path === '/notes' || path.startsWith('/notes/')) { if (method === 'POST') st.posts.push({ path, body }); const r = await noteRoute(rpc, store, method, path, read, staff, owner); return [r.status, r.body]; }
  if (path === '/recent-deliveries/syn-pfd-1') return [200, { source_id: 'syn-pfd-1', supplier: 'PFD', invoice_number: 'SYN-1', invoice_date: '2026-12-08', open_jobs: 0, owner, lines: LINES }];
  if (path === '/recent-deliveries') return [200, { recent: [], months: [] }];
  if (path === '/deliveries') return [200, { owner, staff: STAFF, cards: [] }];
  if (path === '/shift') return [200, { labels_ready: [], counts_done: [], low_arrived_today: [], tags_done_today: 0 }];
  return [200, { owner, staff: STAFF, cards: [], recent: [], months: [], items: [] }];
}

const results = [], errors = [];
const step = async (name, fn) => { try { await fn(); results.push(['pass', name]); } catch (e) { results.push(['FAIL', name + ': ' + String(e.message).split('\n')[0]]); } };
const expect = (c, m) => { if (!c) throw new Error(m); };
const browser = await chromium.launch({ args: ['--lang=en-AU'] });
async function open(owner, viewport = { width: 1180, height: 820 }) {
  const ctx = await browser.newContext({ viewport, hasTouch: true, isMobile: true, deviceScaleFactor: 2, locale: 'en-AU', timezoneId: 'Australia/Melbourne' });
  await ctx.route('**/*', async (route) => {
    const req = route.request(), url = new URL(req.url());
    if (url.protocol === 'file:' || url.protocol === 'data:') return route.continue();
    const body = req.postData() ? JSON.parse(req.postData()) : null;
    const answer = (r) => route.fulfill({ status: r[0], contentType: 'application/json', body: JSON.stringify(r[1]) });
    if (url.pathname.includes('/functions/v1/delivery-app')) return answer(await deliveryApp(req.method(), url.pathname.replace(/^.*\/delivery-app/, ''), url.search, body, !!req.headers()['x-owner-key']));
    if (url.pathname.includes('/functions/v1/owner-cafe-lines')) return answer([200, { cards: [] }]);
    if (/supabase\.(co|in)$/.test(url.hostname)) { st.offPage.production.push(req.method() + ' ' + url.host + url.pathname); return route.abort(); }
    st.offPage.other.push(url.host);
    return route.fulfill({ status: 200, contentType: req.resourceType() === 'stylesheet' ? 'text/css' : 'text/plain', body: '' });
  });
  const p = await ctx.newPage();
  await p.clock.setFixedTime(new Date(NOW));
  p.on('pageerror', e => errors.push(String(e)));
  p.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
  await p.goto('file://' + page_ + '#key=' + 'd'.repeat(48) + (owner ? '&owner=' + 'e'.repeat(48) : ''));
  return p;
}
const shot = async (p, name) => {
  if (!shots) return;
  await p.addStyleTag({ content: 'body{position:relative}#tabs{position:absolute!important}' });
  await p.screenshot({ path: `${shots}/${name}.png`, fullPage: true });
  await p.addStyleTag({ content: 'body{position:static}#tabs{position:fixed!important}' });
};
const nameBtn = (p, n) => p.locator('#app .grid button.big', { hasText: new RegExp(`^${n}$`) });

const p = await open(false);
await step('Today: Coming up strip (scrolls, opens on today), today\'s delivery notes in the notes, use-by window', async () => {
  await p.getByRole('heading', {name:'Coming up'}).waitFor();
  await p.locator('.cstrip button').first().waitFor();
  expect(await p.locator('.cstrip button').count() === 42, 'strip days');
  const visible = await p.locator('.cstrip').evaluate(el => {
    const bounds=el.getBoundingClientRect();
    return [...el.querySelectorAll('button')].filter(b=>{const r=b.getBoundingClientRect();return r.left>=bounds.left-1 && r.right<=bounds.right+1}).length;
  });
  expect(visible===7,'seven days visible by default');
  const xs = async () => [(await p.locator('.cstrip').boundingBox()).x, (await p.locator('.cstrip button.today').boundingBox()).x];
  let [sx, tx] = await xs();
  expect(Math.abs(sx - tx) < 3, `opens on today ${sx} ${tx}`);
  await p.getByRole('button', { name: 'Later days' }).tap(); await p.waitForTimeout(700);
  [sx, tx] = await xs(); expect(tx < sx - 100, '› scrolls to later days');
  await p.getByRole('button', { name: 'Earlier days' }).tap(); await p.waitForTimeout(700);
  await p.getByRole('button', { name: 'Earlier days' }).tap(); await p.waitForTimeout(700);
  [sx, tx] = await xs(); expect(tx > sx + 100, '‹ scrolls to earlier days');
  if (shots) await p.screenshot({ path: `${shots}/cal-1b-today-earlier.png`, clip: { x: 0, y: 0, width: 1180, height: 400 } });
  await p.locator('#calstrip').getByRole('button', { name: 'Today', exact: true }).tap(); await p.waitForTimeout(700);
  [sx, tx] = await xs(); expect(Math.abs(sx - tx) < 3, 'Today button scrolls back');
  const strip = await p.locator('#calstrip').innerText();
  expect(strip.includes('Today · Tue 8') && strip.includes('Ricotta') && strip.includes('PFD'), strip);
  await p.locator('#caltoday .nnote').first().waitFor();
  const today = await p.locator('#caltoday').innerText();
  expect(today.includes('Wedding order: 40 sourdough rolls') && today.includes('Check the PFD order') && today.includes("Delivery or order"), today);
  await p.locator('#notes .nnote').first().waitFor();
  const notes = await p.locator('#notes').innerText();
  expect(notes.includes('Ricotta') && notes.includes('Milk Bio') && notes.includes('Yoghurt'), 'use-by within 3 days missing: ' + notes);
  expect(!notes.includes('Pesto') && !notes.includes('Brie'), 'use-by more than 3 days away shown on Today: ' + notes);
  await shot(p, 'cal-1-today');
});
await step('Today: Skip today on a weekly note (tap name), then Done on the one-day note', async () => {
  await p.locator('#caltoday .nnote', { hasText: 'PFD order' }).getByRole('button', { name: 'Skip today' }).tap();
  await p.getByText('Only this day is skipped').waitFor();
  await nameBtn(p, 'Rach').tap();
  await p.getByText('Skipped.').waitFor();
  await p.locator('#caltoday .nnote', { hasText: 'Wedding order' }).getByRole('button', { name: 'Done' }).tap();
  await nameBtn(p, 'Fern').tap();
  await p.getByText('Ticked off.').waitFor();
  await p.locator('#caltoday p.muted').first().waitFor();
  const t = await p.locator('#caltoday').innerText();
  expect(t.includes('✓ Done: Wedding order') && t.includes('Skipped: Check the PFD order'), t);
  expect(psql(`select string_agg(action || ':' || by, ',' order by action) from calendar_note_days`) === 'done:Fern,skipped:Rach', 'db marks');
});
await step('Calendar: month grid with use-by, delivery notes, reminders (no usual-supplier labels); day panel', async () => {
  await p.getByRole('button', { name: 'Open calendar' }).tap();
  await p.locator('.cgrid button.cd.sel').waitFor();
  expect(await p.locator('.cgrid button.cd').count() === 42, 'month cells');
  const title = await p.locator('#cal h2').first().innerText();
  expect(title === 'December 2026', title);
  const side = await p.locator('#cal-day').innerText();
  expect(side.includes('Tuesday 8 December') && side.includes('Ricotta') && side.includes('Done by Fern') && side.includes('Skipped by Rach') && !side.includes('Usually delivers'), side);
  const cell17 = await p.locator('.cgrid button.cd', { hasText: /^17/ }).innerText();
  expect(cell17.includes('Brie'), cell17);
  await shot(p, 'cal-2-month');
});
await step('Calendar: Heads-up and Unfinished job notes show on the day they were added (Sun 6), with the legend', async () => {
  const cell6 = await p.locator('.cgrid button.cd', { hasText: /^6/ }).first().innerText();
  expect(cell6.includes('Coffee machine group 2') && cell6.includes('Half the spice shelf'), cell6);
  const legend = await p.locator('.clegend').innerText();
  expect(legend.includes('Heads-up') && legend.includes('Unfinished job'), legend);
  await p.locator('.cgrid button.cd', { hasText: /^6/ }).first().tap();
  const side = await p.locator('#cal-day').innerText();
  expect(side.includes('Sunday 6 December') && side.includes('Heads-up') && side.includes('Unfinished job') && side.includes('Added by Hen'), side);
  await shot(p, 'cal-2b-shift-notes');
});
await step('Calendar: tap a day, then week view', async () => {
  await p.locator('.cgrid button.cd', { hasText: /^11/ }).first().tap();
  const side = await p.locator('#cal-day').innerText();
  expect(side.includes('Friday 11 December') && side.includes('Christmas hampers') && !side.includes('Usually delivers'), side);
  await p.getByRole('button', { name: 'Week', exact: true }).tap();
  await p.locator('.cgrid.week').waitFor();
  expect(await p.locator('.cgrid button.cd').count() === 7, 'week cells');
  await shot(p, 'cal-3-week');
  await p.getByRole('button', { name: 'Month', exact: true }).tap();
  await p.locator('.cgrid:not(.week)').waitFor();
});
await step('Add to calendar: a standing weekly order note with supplier, start and end; saved to the database', async () => {
  await p.getByRole('button', { name: '+ Add to calendar' }).tap();
  await p.getByRole('button', { name: 'Delivery or order', exact: true }).tap();
  await p.getByRole('button', { name: 'Café', exact: true }).tap();
  await p.locator('#cf-sup-q').fill('riv');
  await p.locator('#cf-sup-res button', { hasText: 'Riverina' }).waitFor();
  expect(await p.locator('#cf-sup-res button').count() === 1, 'supplier matches');
  await shot(p, 'cal-4a-supplier-search');
  await p.locator('#cf-sup-res button', { hasText: 'Riverina' }).tap();
  await p.locator('.pill.staff', { hasText: 'Riverina' }).waitFor();
  await p.locator('#cf-body').fill('Riverina: add 2 extra trays of eggs for the weekend');
  await p.getByRole('button', { name: 'Every week' }).tap();
  await p.getByRole('button', { name: 'Fri', exact: true }).tap();   // the start day (Fri 11) is already picked: this unpicks it
  await p.getByRole('button', { name: 'Thu', exact: true }).tap();
  expect((await p.locator('#app .card').last().innerText()).includes('every Thursday. First one Thu 17 Dec'), await p.locator('#app .card').last().innerText());
  await p.locator('#cf-start').fill('2026-12-10');
  await p.locator('#cf-start').dispatchEvent('change');
  await p.locator('#cf-end').fill('2027-01-28');
  await p.locator('#cf-end').dispatchEvent('change');
  await p.getByText('every Thursday. First one Thu 10 Dec, until Thu 28 Jan').waitFor();
  await shot(p, 'cal-4-add-standing');
  await nameBtn(p, 'Hen').tap();
  await p.getByText('Added. First one Thu 10 Dec.').waitFor();
  const side = await p.locator('#cal-day').innerText();
  expect(side.includes('Riverina: add 2 extra trays') && side.includes('Every Thursday until 28 Jan'), side);
  expect(psql(`select repeat || ' ' || weekdays::text || ' ' || start_on || ' ' || end_on || ' ' || supplier || ' ' || created_by from calendar_notes where body like 'Riverina:%'`) === 'weekly {4} 2026-12-10 2027-01-28 Riverina Hen', 'db row');
});
await step('Add to calendar: a one-off note; "Use-by date" keeps the same 5 types and the date', async () => {
  await p.locator('.cgrid button.cd', { hasText: /^22/ }).first().tap();
  await p.getByRole('button', { name: '+ Add to this day' }).tap();
  await p.getByRole('button', { name: 'Use-by date' }).tap();
  await p.locator('#nf-useby').waitFor();
  const types = await p.locator('#app .row.days').first().locator('button').allInnerTexts();
  expect(types.join('|') === 'Use-by date|Delivery or order|Reminder|Heads-up|Unfinished job', 'same 5 types: ' + types.join('|'));
  await shot(p, 'cal-4b-add-use-by');
  expect(await p.locator('#nf-useby').inputValue() === '2026-12-22', 'use-by preset');
  await p.locator('#nf-q').fill('Not a real item');
  await p.getByRole('button', { name: /Not listed/ }).tap().catch(() => {});
  await p.getByRole('button', { name: 'Cancel' }).tap();
  await p.locator('.cgrid').waitFor();
  await p.getByRole('button', { name: '+ Add to calendar' }).tap();
  await p.getByRole('button', { name: 'Reminder', exact: true }).tap();
  await p.locator('#cf-body').fill('Stocktake the cool room before the break');
  await p.locator('#cf-start').fill('2026-12-23'); await p.locator('#cf-start').dispatchEvent('change');
  await nameBtn(p, 'Deb').tap();
  await p.getByText('Added to Wed 23 Dec.').waitFor();
});
await step('Calendar: Stop a note someone else added is refused; the adder can stop it', async () => {
  await p.locator('.cgrid button.cd', { hasText: /^23/ }).first().tap();
  await p.locator('#cal-day .citem', { hasText: 'Stocktake' }).getByRole('button', { name: 'Remove note' }).tap();
  await nameBtn(p, 'Fern').tap();
  await p.getByText('Only Deb or Josh can stop this note.').waitFor();
  await nameBtn(p, 'Deb').tap();
  await p.getByText("Stopped. It won't show from today on.").waitFor();
});
await step('Delivery: Add use-by dates (pick dates on two lines, tap name) makes two Use soon notes', async () => {
  await p.evaluate(() => ubScreen('syn-pfd-1'));
  await p.getByText('Pick a date only for things that need using up').waitFor();
  await p.locator('.citem', { hasText: 'Ricotta' }).getByRole('button', { name: 'Tomorrow' }).tap();
  await p.locator('.citem', { hasText: 'HALOUMI' }).locator('input[type=date]').fill('2026-12-20');
  await p.locator('.citem', { hasText: 'HALOUMI' }).locator('input[type=date]').dispatchEvent('change');
  await p.getByText('Tap your name to save 2 use-by dates').waitFor();
  await shot(p, 'cal-5-delivery-use-by');
  await nameBtn(p, 'George').tap();
  await p.getByText("Saved. They're on the calendar now.").waitFor();
  expect(psql(`select string_agg(coalesce(s.name, n.item_text) || '@' || n.use_by, ',' order by n.use_by) from shift_notes n left join stock_items s on s.id = n.stock_item_id where n.created_by = 'George'`)
    === 'Ricotta Paesanella 1kg (synthetic)@2026-12-09,HALOUMI 1KG@2026-12-20', 'db use-by rows');
  await shot(p, 'cal-6-delivery-saved');
});
await step('Use soon from Add a note with a far date: flash says when it reaches Today', async () => {
  await p.evaluate(() => { TAB = 'today'; homeScreen(); });
  await p.getByRole('button', { name: 'Add a note' }).tap();
  await p.getByRole('button', { name: 'Use-by date', exact: true }).tap();
  await p.locator('#nf-useby').fill('2026-12-19'); await p.locator('#nf-useby').dispatchEvent('change');
  await p.locator('#nf-q').fill('Sourdough');
  await p.getByRole('button', { name: /Not listed/ }).tap();
  await nameBtn(p, 'Talia').tap();
  await p.getByText("Note added. It's on the calendar now, and shows on Today from Wed 16 Dec.").waitFor();
});
const o = await open(true);
await step('owner: Josh can stop anyone\'s note; names start with Josh', async () => {
  await o.getByRole('button', { name: 'Open calendar' }).tap();
  await o.locator('.cgrid button.cd', { hasText: /^13/ }).first().tap();
  await o.locator('#cal-day .citem', { hasText: 'croissants' }).waitFor();
  await o.locator('#cal-day .citem', { hasText: 'croissants' }).getByRole('button', { name: 'Stop repeating' }).tap();
  expect(await o.locator('#app .grid button.big').first().innerText() === 'Josh', 'Josh first');
  await o.getByRole('button', { name: 'Back' }).tap();
  await o.locator('.cgrid').waitFor();
});
const n = await open(false, { width: 820, height: 1180 });
await step('portrait iPad: the day list sits under the month grid', async () => {
  await n.getByRole('button', { name: 'Open calendar' }).tap();
  await n.locator('#cal-day h3').waitFor();
  const g = await n.locator('.cgrid').boundingBox(), d = await n.locator('#cal-day').boundingBox();
  expect(d.y > g.y + g.height - 2, `day panel at ${d.y}, grid ends ${g.y + g.height}`);
  await shot(n, 'cal-7-portrait');
});
// the refused Stop (403) is logged by the browser as a failed resource; that one is expected
await step('no page or console errors', async () => { const e = errors.filter(x => !/status of 403/.test(x)); expect(!e.length, e.join(' | ')); });
await step('no request reached a production service', async () => expect(!st.offPage.production.length, st.offPage.production.join(' | ')));
await browser.close();
execFileSync('dropdb', ['--if-exists', DB]);

for (const [s, m] of results) console.log(`${s}: ${m}`);
const failed = results.filter(r => r[0] !== 'pass').length;
console.log(`${results.length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
