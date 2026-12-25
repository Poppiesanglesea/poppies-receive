// The Edge code and the real SQL together, on a throwaway PostgreSQL. Started by run_owner_home_local.sh. All names and amounts are made up.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { randomUUID as uuid } from 'node:crypto';
import { handle } from '../../supabase/functions/owner-home/core.ts';

const DB = process.argv[2] ?? process.env.OWNER_DB, KEY = 'a'.repeat(48);
const psql = (sql) => new Promise((ok, no) => { const p = execFile('psql', ['-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1', '-d', DB, '-f', '-'], { maxBuffer: 1e8 }, (e, out, err) => e ? no(new Error(err)) : ok(out.trim())); p.stdin.end(sql); });
const lit = (v) => v === null || v === undefined ? 'null' : `'${String(typeof v === 'object' ? JSON.stringify(v) : v).replace(/'/g, "''")}'`;
// as the service role, the way Supabase calls it
const rpc = async (fn, args) => { try { return { data: JSON.parse(await psql(`set role service_role; select public.${fn}(${Object.entries(args).map(([k, v]) => `${k} => ${lit(v)}`).join(', ')});`)), error: null }; } catch (e) { return { data: null, error: { message: e.message } }; } };
const NOW = new Date('2026-12-25T07:00:00Z');   // Friday 6 pm in Melbourne
const go = (path, body) => handle(rpc, async () => KEY, body ? 'POST' : 'GET', path, new Headers({ 'x-owner-key': KEY }), async () => body, () => NOW);
const act = (action, body, op_id = uuid()) => go('/act', { op_id, action, body });
const one = async (sql) => psql(sql);
const code = (r) => [r.status, r.body.code ?? 'ok'];

test('performance uses real coverage, equal periods, and no future bills', async () => {
  await psql(`insert into reporting.refresh_log(refreshed_at) values ('2026-12-25 17:33+11'); insert into square_poll_log(ran_at,status) values ('2026-12-25 17:40+11','ok');
    insert into deputy_sync_runs(finished_at,status) values ('2026-12-25 06:20+11','ok'); insert into xero_sync_state values ('Invoices','2026-12-25 17:17+11');
    insert into reporting.mv_daily_sales_dept select d::date, x.dept, x.s from generate_series('2026-11-01'::date,'2026-12-25','1 day') d, (values ('Cafe',100),('Grocer',50),('Garden',10),('Gift Store',20),('Unassigned',1)) x(dept,s);
    insert into labour_daily select d::date, x.a, 5, x.c from generate_series('2026-11-02'::date,'2026-12-20','1 day') d, (values ('Cafe',20),('Kitchen',10),('Retail',10),('Gifts/Garden',6)) x(a,c);
    insert into v_xero_stock_purchases_daily values ('2026-12-20','Cafe',300),('2026-12-25','Garden',40),('2026-12-29','Cafe',9999),('2027-08-01','Grocer',8888),('2026-11-10','Cafe',200);
    insert into reporting.mv_weekly_dept_pnl values ('2026-12-14','2026-12-20','Gift Store',100,50,20),('2026-12-14','2026-12-20','Garden',100,100,60),('2026-12-14','2026-12-20','Whole business',999,999,1),('2026-12-21','2026-12-27','Cafe',9,9,1),('2026-12-07','2026-12-13','Garden',80,80,40),('2027-08-02','2027-08-08','Grocer',5,5,1);`);
  const { body: b } = await go('/performance');
  assert.equal(b.sales.to, '2026-12-24');                          // today isn't finished
  const [w, m] = b.sales.periods; const at = (l, d) => l.find((x) => x.department === d);
  assert.deepEqual([w.from, w.to, w.before_from, w.before_to, w.traded, w.before_traded], ['2026-12-18', '2026-12-24', '2026-12-11', '2026-12-17', 7, 7]);
  assert.equal(at(w.departments, 'Gift & Garden').now, 210); assert.equal(at(m.departments, 'Cafe').now, 2800); assert.equal(at(w.departments, 'Not allocated').now, 7);
  assert.equal(b.sales.daily.length, 14);
  assert.deepEqual([b.labour.from, b.labour.to, b.labour.days, b.labour.missing], ['2026-12-14', '2026-12-20', 7, 0]);
  assert.deepEqual([at(b.labour.departments, 'Cafe').cost, at(b.labour.departments, 'Cafe').sales, b.labour.sales], [210, 700, 1267]);   // sales for the labour dates, not the newest week
  assert.deepEqual([b.margin.from, b.margin.departments.length, at(b.margin.departments, 'Gift & Garden').costed, at(b.margin.departments, 'Gift & Garden').cost], ['2026-12-14', 1, 150, 80]);
  assert.equal(b.spend.departments.reduce((n, x) => n + (x.now ?? 0), 0), 340);
  assert.deepEqual(b.spend.future, { days: 2, amount: 18887 }); assert.equal(at(b.spend.departments, 'Cafe').before, 200);
});
test('a labour gap is reported, and a stalled sync pulls the sales date back', async () => {
  await psql(`delete from labour_daily where cal_date = '2026-12-16'; update square_poll_log set ran_at = '2026-12-23 12:00+11';`);
  const { body: b } = await go('/performance');
  assert.equal(b.labour.missing, 1); assert.equal(b.sales.to, '2026-12-22');
  await psql(`delete from xero_sync_state; delete from square_poll_log`);
  const { body: c } = await go('/performance');
  assert.deepEqual([c.sales, c.labour, c.margin, c.spend], [null, null, null, null]);   // never treated as zero or as today
});
test('team: finished days only, no leave, nothing for today', async () => {
  await psql(`insert into labour_shifts_api(employee_name,area,cal_date,start_time,end_time,total_time,is_leave,discarded,time_approved) values
    ('Ana','Cafe','2026-12-23','2026-12-23 07:00+11','2026-12-23 15:00+11',7.5,false,false,true),('Ben','Kitchen','2026-12-24','2026-12-24 07:00+11',null,null,false,false,false),
    ('Cat','Cafe','2026-12-24','2026-12-24 08:00+11','2026-12-24 14:00+11',6,false,false,true),('Lee','Cafe','2026-12-24',null,null,8,true,false,true),('Del','Cafe','2026-12-24',null,null,8,false,true,true),('Now','Cafe','2026-12-25','2026-12-25 07:00+11',null,null,false,false,false)`);
  const { body: b } = await go('/team');
  assert.deepEqual(b.days.map((d) => [d.date, d.shifts.map((s) => s.name)]), [['2026-12-24', ['Cat']], ['2026-12-23', ['Ana']]]);
  assert.deepEqual(b.unfinished, [{ date: '2026-12-24', count: 1 }]);              // Ben has no finish, so he's counted, not listed
  assert.equal(b.approved_to, '2026-12-23'); assert.ok(!/break|on_now|cost/i.test(JSON.stringify(b)));
});
test('shop request: guarded, replayed once, refused when stale', async () => {
  const id = +(await one(`select order_request_add('{"free_text":"Test lemons"}', gen_random_uuid(), 'Local A')->'body'->'request'->>'id'`)), op = uuid();
  const b = { id, expect: 'open', to: 'on_order' };
  assert.deepEqual(code(await act('shop_request', b, op)), [200, 'ok']);
  assert.equal((await act('shop_request', b, op)).body.replayed, true);
  assert.deepEqual(code(await act('shop_request', { ...b, to: 'cancelled' }, op)), [409, 'op_reused']);
  assert.deepEqual(code(await act('shop_request', { ...b, to: 'received' })), [409, 'changed']);
  assert.equal((await go('/requests')).body.shop.find((x) => x.id === id).status, 'on_order');
  assert.deepEqual(code(await act('shop_request', { id: 99999, expect: 'open', to: 'received' })), [404, 'missing']);
  assert.deepEqual(code(await act('shop_request', { id: 'x', expect: 'open', to: 'received' })), [400, 'invalid']);
});
test('kitchen request: version guard, and the same item on both lists is pointed out', async () => {
  const add = (by, qty) => psql(`select kitchen.request_add(gen_random_uuid(), '${by}', '{"item":"Test lemons","item_key":"lemon test","qty":"${qty}","area":"Kitchen"}', now())->'body'->'request'->>'id'`);
  const id = +(await add('Ana', '2 kg')); await add('Ben', '5 kg');
  const r = (await go('/requests')).body, k = r.kitchen.find((x) => x.id === id);
  assert.equal(k.qty, '2 kg'); assert.equal(k.also[0].qty, '5 kg'); assert.equal(k.twin, 'Test lemons'); assert.ok(r.shop.some((s) => s.twin));
  assert.deepEqual(code(await act('kitchen_request', { id, version: 1, do: 'ordered' })), [409, 'changed']);
  assert.deepEqual(code(await act('kitchen_request', { id, version: k.version })), [400, 'invalid']);
  assert.deepEqual(code(await act('kitchen_request', { id, version: k.version, do: 'ordered' })), [200, 'ok']);
});
test('two saves at the same moment: one wins', async () => {
  const id = +(await one(`select order_request_add('{"free_text":"Race item"}', gen_random_uuid(), 'Local A')->'body'->'request'->>'id'`));
  const r = await Promise.all(['received', 'cancelled'].map((to) => act('shop_request', { id, expect: 'open', to })));
  assert.deepEqual(r.map((x) => x.status).sort(), [200, 409]);
  const n = +(await one(`select shift_note_add(gen_random_uuid(),'unfinished','Grocer','Ask Josh: same tap?',null,null,null,null,null,'Local A',false,'2026-12-25 12:00+11')->'body'->'note'->>'id'`)), op = uuid();
  const q = await Promise.all([1, 2].map(() => act('question', { id: n, expect: 'Ask Josh: same tap?', answer: 'Yes' }, op)));
  assert.deepEqual(q.map((x) => x.status), [200, 200]); assert.equal(await one(`select count(*) from shift_notes where body like 'Josh to Local A: Yes%'`), '1');
});
test('questions: answer and close together', async () => {
  const id = +(await one(`select shift_note_add(gen_random_uuid(),'unfinished','Cafe','Ask Josh: open Monday?',null,null,null,null,null,'Local B',false,'2026-12-25 12:00+11')->'body'->'note'->>'id'`));
  assert.equal((await go('/decisions')).body.counts.questions.count, 1);
  assert.ok((await go('/today')).body.notes.some((n) => n.id === id && n.question));
  assert.deepEqual(code(await act('note_done', { id, expect: 'Ask Josh: open Monday?' })), [400, 'invalid']);
  assert.deepEqual(code(await act('question', { id, expect: 'something else', answer: 'x' })), [409, 'changed']);
  assert.deepEqual(code(await act('question', { id, expect: 'Ask Josh: open Monday?', answer: 'x'.repeat(201) })), [400, 'invalid']);
  assert.deepEqual(code(await act('question', { id, expect: 'Ask Josh: open Monday?', answer: 'Yes, 8 to 2' })), [200, 'ok']);
  assert.equal(await one(`select kind||'|'||department||'|'||body from shift_notes order by id desc limit 1`), 'heads_up|Cafe|Josh to Local B: Yes, 8 to 2 (You asked: open Monday?)');
  assert.deepEqual(code(await act('question', { id, expect: 'Ask Josh: open Monday?', answer: 'Again' })), [409, 'changed']);
});
test('emails, waste, jobs, playlist', async () => {
  await psql(`insert into kitchen.mail(message_id,sent_at,read_at,parser,kind,reason) values ('aaaaaaaa1','2026-12-25 09:00+11',now(),1,'review','Unclear'); insert into staff_waste.entries(op,logged,item,department,qty,unit,reason,staff,note,square_status)
    values ('11111111-1111-4111-8111-111111111111','2026-12-25 09:00+11','Test loaf','Cafe',2,'units','Spoiled','Local A','','Check needed')`);
  assert.deepEqual(code(await act('mail_seen', { id: 'aaaaaaaa1' })), [200, 'ok']); assert.deepEqual(code(await act('mail_seen', { id: 'aaaaaaaa1' })), [409, 'changed']);
  const op = '11111111-1111-4111-8111-111111111111';
  assert.deepEqual(code(await act('waste', { op, decision: 'Deleted' })), [400, 'invalid']); assert.deepEqual(code(await act('waste', { op, decision: 'Void' })), [200, 'ok']); assert.deepEqual(code(await act('waste', { op, decision: 'Checked' })), [409, 'changed']);
  const job = { kind: 'reminder', body: 'Clean test fridge', repeat: 'weekly', weekdays: [5], department: null, supplier: null, start: '2026-12-25', end: null };
  assert.deepEqual(code(await act('job_add', job)), [200, 'ok']); assert.equal((await act('job_add', { ...job, start: '2026-12-01' })).status, 400);
  const j = (await go('/settings')).body.repeating[0]; assert.equal(j.body, 'Clean test fridge'); assert.equal((await go('/today')).body.jobs[0].body, 'Clean test fridge');
  assert.deepEqual(code(await act('job_stop', { id: j.id, expect: 'Clean test fridge' })), [200, 'ok']); assert.deepEqual(code(await act('job_stop', { id: j.id, expect: 'Clean test fridge' })), [409, 'changed']);
  assert.deepEqual(code(await act('playlist', { expect: null, name: 'Morning' })), [200, 'ok']); assert.deepEqual(code(await act('playlist', { expect: null, name: 'Loud' })), [409, 'changed']); assert.equal((await go('/settings')).body.playlist, 'Morning');
});
test('devices: lock, turn off, change, and never the PIN or key', async () => {
  const id = await one(`insert into kitchen.devices(public_key,paired_at,last_seen,name,opens,apps,pin,buyer_until) values ('{"x":"SECRETKEY"}',now(),now(),'Bench','kitchen','{kitchen,shop}','SECRETPIN',now()+interval '1 year') returning id`);
  await psql(`insert into kitchen.passes values (repeat('a',64),'${id}',now()+interval '1 day')`);
  const dev = async () => { const b = (await go('/settings')).body; assert.ok(!/SECRET|public_key/.test(JSON.stringify(b))); return b.devices.find((x) => x.id === id); };
  const d = await dev(); assert.ok(d.buyer_until);
  assert.deepEqual(code(await act('device', { id, tag: d.tag, do: 'save', name: 'Bench', apps: ['kitchen'], opens: 'grocer' })), [400, 'invalid']);
  assert.deepEqual(code(await act('device', { id, tag: d.tag, do: 'save', name: 'Pass bench', apps: ['kitchen'], opens: 'kitchen' })), [200, 'ok']);
  assert.equal(await one('select count(*) from kitchen.passes'), '0');           // shop taken away: its shop pass goes with it
  assert.deepEqual(code(await act('device', { id, tag: d.tag, do: 'lock' })), [409, 'changed']);
  assert.ok((await dev()).buyer_until);                                          // kitchen is still allowed, so ordering stays open
  assert.deepEqual(code(await act('device', { id, tag: (await dev()).tag, do: 'save', name: 'Pass bench', apps: ['shop'], opens: 'home' })), [200, 'ok']);
  assert.equal(await one(`select buyer_until is null from kitchen.devices where id = '${id}'`), 't');   // kitchen taken away closes ordering, as the kitchen app does
  assert.deepEqual(code(await act('device', { id, tag: (await dev()).tag, do: 'lock' })), [200, 'ok']); const l = await dev(); assert.equal(l.locked, true); assert.equal(l.buyer_until, null);
  assert.deepEqual(code(await act('device', { id, tag: l.tag, do: 'off' })), [200, 'ok']); assert.deepEqual(code(await act('device', { id, tag: (await dev()).tag, do: 'save', name: 'x', apps: ['shop'], opens: 'home' })), [409, 'changed']);
  const np = await one(`insert into kitchen.devices(public_key,paired_at,last_seen) values ('{}',now(),now()) returning id`), nd = (await go('/settings')).body.devices.find((x) => x.id === np);
  assert.deepEqual(code(await act('device', { id: np, tag: nd.tag, do: 'lock' })), [400, 'no_pin']);
});
test('staff names and supplier days: stale lists refused, other fields kept', async () => {
  const names = (await go('/settings')).body.staff;
  assert.deepEqual(code(await act('staff', { do: 'add', name: 'Zed', expect: names })), [200, 'ok']); assert.deepEqual(code(await act('staff', { do: 'add', name: 'Yan', expect: names })), [409, 'changed']);
  const now = [...names, 'Zed']; assert.deepEqual(code(await act('staff', { do: 'add', name: 'zed', expect: now })), [409, 'exists']); assert.deepEqual(code(await act('staff', { do: 'add', name: 'a,b', expect: now })), [400, 'invalid']);
  assert.deepEqual(code(await act('staff', { do: 'remove', name: 'Zed', expect: now })), [200, 'ok']); assert.deepEqual((await go('/settings')).body.staff, names);
  await psql(`insert into suppliers(name) values ('Test Dairy')`);
  assert.deepEqual(code(await act('schedule', { supplier: 'Test Dairy', set: { order_days: ['Mon'], cutoff_local: '13:00' }, expect: { order_days: null, cutoff_local: null } })), [200, 'ok']);
  assert.deepEqual(code(await act('schedule', { supplier: 'Test Dairy', set: { order_days: ['Tue'] }, expect: { order_days: null } })), [409, 'changed']);
  assert.deepEqual(code(await act('schedule', { supplier: 'Test Dairy', set: { order_days: ['Tue'] }, expect: {} })), [400, 'invalid']);
  assert.deepEqual(code(await act('schedule', { supplier: 'Test Dairy', set: { order_days: ['Tue'] }, expect: { order_days: ['Mon'] } })), [200, 'ok']);
  const s = (await go('/settings')).body.schedules.find((x) => x.save_as === 'Test Dairy'); assert.deepEqual([s.order_days, s.cutoff_local], [['Tue'], '13:00']);
});
test('one broken source leaves the other counts standing', async () => {
  await psql('alter table staff_waste.entries rename to entries_x');
  try { const c = (await go('/decisions')).body.counts; assert.equal(c.waste, null); assert.equal(c.questions.count, 0); assert.equal((await go('/today')).status, 503); assert.equal((await go('/requests')).status, 200); }
  finally { await psql('alter table staff_waste.entries_x rename to entries'); }
});
test('nobody but the service role can call or read any of it', async () => {
  assert.equal(await one(`select count(*) from pg_proc p where p.proname like 'owner\\_home\\_%' and (has_function_privilege('anon',p.oid,'execute') or has_function_privilege('authenticated',p.oid,'execute'))`), '0');
  assert.equal(await one(`select bool_or(has_table_privilege(r,t,'select') or has_table_privilege(r,t,'insert')) from unnest(array['anon','authenticated','service_role']) r, unnest(array['owner_home_ops','owner_home_prefs']) t`), 'f');
  assert.equal(await one(`select count(*) from pg_proc where proname like 'owner\\_home\\_%' and prosecdef and has_function_privilege('kitchen_app',oid,'execute')`), '0');
});
