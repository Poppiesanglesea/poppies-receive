#!/usr/bin/env node
// Browser smoke for Remove (v38, 7 Dec 2026; built from smoke-calendar.mjs), end to end against a DISPOSABLE local PostgreSQL: real Chromium at
// iPad landscape (1180x820, touch) with index.html from this repo; /calendar and /notes requests run through the real
// Edge route code (calendar.ts, notes.ts) and the real database functions (migrations 20261207/08/09, 20261213, 20261215 + 20261216) in a
// fresh local database. Other app requests get empty synthetic replies; any Supabase host is refused and fails the run.
// The page clock and the database "now" are fixed at Tue 8 Dec 2026 9:15am Melbourne. Synthetic notes and items only.
//   PGHOST=/tmp PGPORT=54329 PGUSER=postgres node --experimental-strip-types scripts/smoke-remove.mjs [screenshot-dir]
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

const DB = 'poppies_remove_smoke', NOW = '2026-12-07T22:15:00Z';   // Tue 8 Dec 2026 9:15am Melbourne (AEDT)
const SUN = '2026-12-06T00:30:00Z';                              // seeded on Sun 6 Dec
const psql = (sql, db = DB) => execFileSync('psql', ['-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1', '-d', db, '-c', sql], { encoding: 'utf8' }).trim();
const psqlFile = (f, one = true) => execFileSync('psql', ['-X', '-q', '-v', 'ON_ERROR_STOP=1', ...(one ? ['-1'] : []), '-d', DB, '-f', dbdir + f], { encoding: 'utf8' });
execFileSync('dropdb', ['--if-exists', DB]); execFileSync('createdb', [DB]);
psqlFile('tests/local/ordering_base.sql', false);
for (const f of ['migrations/20261130_ordering_v1_01.sql']) psqlFile(f);
psql(`create schema storage; create table storage.buckets (id text primary key, name text not null, public boolean default false, file_size_limit bigint, allowed_mime_types text[])`);
for (const f of ['20261207_shift_notes', '20261208_shift_notes_use_soon_item', '20261209_shift_notes_use_soon_optional_text', '20261213_calendar_notes', '20261215_calendar_shift_notes', '20261216_remove_notes']) psqlFile(`migrations/${f}.sql`);

// literal for a named argument
const lit = (k, v) => v === null || v === undefined ? 'null' : Array.isArray(v) ? `array[${v.map(Number).join(',')}]::smallint[]`
  : typeof v === 'number' || typeof v === 'boolean' ? String(v) : `'${String(v).replace(/'/g, "''")}'`;
const NOW_FNS = /^(shift_notes_list|shift_note_add|shift_note_done|shift_note_pin|shift_notes_history|calendar_range|calendar_note_add|calendar_note_mark|calendar_note_stop|shift_note_remove|calendar_note_remove)$/;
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

const removeOn = (box, text) => box.locator('.card, .citem').filter({ hasText: text }).getByRole('button', { name: 'Remove', exact: true });
const p = await open(false);
await step('Today: every note card has Remove', async () => {
  await p.locator('#notes .card').first().waitFor();
  expect(await p.locator('#notes .card button.rmbtn').count() === await p.locator('#notes .card').count(), 'a Remove on each open note');
  expect(await p.locator('#caltoday .card button.rmbtn').count() >= 1, 'Remove on today\'s calendar cards');
  if (shots) await p.locator('#notes').screenshot({ path: `${shots}/rm-1-today-notes.png` });
});
await step('Today: Remove a use-by note -> only the adder offered -> Removed, gone from Today', async () => {
  await removeOn(p.locator('#notes'), 'Ricotta').tap();
  await p.getByRole('heading', { name: 'Remove this?' }).waitFor();
  const names = await p.locator('#app .grid button.big').allTextContents();
  expect(names.join() === 'Fern', 'names ' + names);
  await shot(p, 'rm-2-confirm');
  await nameBtn(p, 'Fern').tap();
  await p.locator('#notes .note.ok', { hasText: 'Removed.' }).waitFor();
  expect(await p.locator('#notes').getByText('Ricotta').count() === 0, 'ricotta still on Today');
  if (shots) await p.locator('#notes').screenshot({ path: `${shots}/rm-3-today-after.png` });
});
await step('Calendar: day panel has Remove on each item; Josh\'s note on a staff iPad says ask Josh', async () => {
  await p.locator('#calstrip button.today').tap();
  await p.locator('#cal-day h3').waitFor();
  const side = p.locator('#cal-day');
  expect(await side.locator('.citem').count() === await side.locator('button.rmbtn').count(), 'Remove on every item');
  expect(await side.getByRole('button', { name: 'Remove note' }).count() === 0, 'old Remove note button gone');
  expect(await side.getByRole('button', { name: 'Stop repeating' }).count() >= 1, 'Stop repeating kept');
  await shot(p, 'rm-4-calendar-day');
  await removeOn(side, 'Wedding order').tap();
  await p.getByText('Only Josh can remove this. Ask Josh.').waitFor();
  expect(await p.locator('#app .grid button.big').count() === 0, 'no names offered');
  await shot(p, 'rm-5-not-yours');
  await p.getByRole('button', { name: 'Back' }).tap();
});
await step('Calendar: Greta removes her hampers note on Fri 11 Dec; chip gone from the grid', async () => {
  await p.locator('.cgrid button.cd', { hasText: 'Christmas hampers' }).tap();
  await removeOn(p.locator('#cal-day'), 'Christmas hampers').tap();
  await nameBtn(p, 'Greta').tap();
  await p.locator('#cal .note.ok', { hasText: 'Removed.' }).waitFor();
  expect(await p.locator('#cal').getByText('Christmas hampers').count() === 0, 'hampers still on the calendar');
  await shot(p, 'rm-6-calendar-after');
});
await p.context().close();
const o = await open(true);
await step('Owner: Josh removes Rach\'s heads-up; history shows Removed by Josh', async () => {
  await o.locator('#notes .card').first().waitFor();
  await removeOn(o.locator('#notes'), 'Coffee machine').tap();
  const names = await o.locator('#app .grid button.big').allTextContents();
  expect(names.join() === 'Josh,Rach', 'names ' + names);
  await nameBtn(o, 'Josh').tap();
  await o.locator('#notes .note.ok', { hasText: 'Removed.' }).waitFor();
  await o.evaluate(() => notesHistory());
  await o.getByText('Removed by Josh', { exact: false }).first().waitFor();
  await shot(o, 'rm-7-history');
});
const db = psql(`select (select count(*) from shift_notes where removed_at is not null) || ',' || (select count(*) from calendar_notes where removed_at is not null) || ',' || (select count(*) from shift_notes) || ',' || (select count(*) from calendar_notes)`);
await step('database: 2 notes and 1 calendar note marked removed, nothing deleted', async () => expect(db === '2,1,8,6', db));
await step('no page errors, no Supabase requests', async () => { expect(!errors.length, errors.join(' | ')); expect(!st.offPage.production.length, st.offPage.production.join()); });
await browser.close();
execFileSync('dropdb', ['--if-exists', DB]);
for (const [r, n] of results) console.log(`${r}: ${n}`);
const failed = results.filter(r => r[0] !== 'pass').length;
console.log(failed ? `${failed} FAILED` : `ALL ${results.length} OK`);
process.exit(failed ? 1 : 0);
