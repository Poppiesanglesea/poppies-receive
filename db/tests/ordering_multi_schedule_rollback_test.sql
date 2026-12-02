-- ordering_multi_schedule integration test, ROLLED BACK. 2 Dec 2026.
-- Run as ONE query: cat db/tests/ordering_multi_schedule_before.sql db/migrations/20261202_ordering_multi_schedule.sql db/tests/ordering_multi_schedule_rollback_test.sql
-- Synthetic supplier (ZZT names); the last statement always raises 'OMS-RESULTS {...}' so everything rolls back.
do $T$
declare r jsonb; v jsonb; n int; s text := 'ZZT Multi';
begin
  insert into suppliers (name, ad_hoc) values (s, false);
  insert into supplier_schedules (supplier_key, supplier_label, order_days, cutoff_local, line_categories)
  values ('zzt multi a', 'ZZT Multi (dairy)', array['Wed','Fri'], '14:00', null),
         ('zzt multi b', 'ZZT Multi (produce)', array['Wed','Sun'], '18:00', array['ZZTCAT']);
  insert into stock_items (name, category, department) values ('ZZT apple', 'ZZTCAT', 'Grocer'), ('ZZT milk', 'ZZTDAIRY', 'Grocer');
  insert into order_sheet_snapshot (sname, stock_item_id, name, needs_order, order_packs, line_value, planning_basis)
  select s, id, name, true, 1, 10, 'purchase' from stock_items where name in ('ZZT apple', 'ZZT milk');

  -- Wednesday: two cards, each with its own line
  perform pg_temp.ck('wed: two cards for the supplier', (select count(*) from order_due_today(date '2026-12-09', timestamptz '2026-12-09 09:00+11') where supplier = s) = 2);
  perform pg_temp.ck('wed: produce card has only the apple',
    (select lines->0->>'name' = 'ZZT apple' and jsonb_array_length(lines) = 1 and schedule_label = 'ZZT Multi (produce)' and to_char(cutoff_local,'HH24:MI') = '18:00'
       from order_due_today(date '2026-12-09', timestamptz '2026-12-09 09:00+11') where schedule_key = 'zzt multi b'));
  perform pg_temp.ck('wed: dairy card has only the milk',
    (select lines->0->>'name' = 'ZZT milk' and jsonb_array_length(lines) = 1 and basket_lines = 1 from order_due_today(date '2026-12-09', timestamptz '2026-12-09 09:00+11') where schedule_key = 'zzt multi a'));
  -- Friday: dairy only; the produce suggestion waits for its own day
  perform pg_temp.ck('fri: one card, apple suggestion left off',
    (select count(*) = 1 and bool_and(jsonb_array_length(lines) = 1 and lines->0->>'name' = 'ZZT milk') from order_due_today(date '2026-12-11', timestamptz '2026-12-11 09:00+11') where supplier = s));
  -- Sunday: produce only; the milk has no claiming schedule, so it shows on the only card due
  perform pg_temp.ck('sun: produce card due, cut-off 18:00',
    (select count(*) = 1 and bool_and(schedule_key = 'zzt multi b') from order_due_today(date '2026-12-06', timestamptz '2026-12-06 09:00+11') where supplier = s));

  -- schedule list: two entries, labelled; single-schedule suppliers unchanged
  v := order_schedule_list();
  perform pg_temp.ck('list: two entries with labels and save_as',
    (select count(*) = 2 and bool_and(x->>'save_as' = x->>'schedule_label') from jsonb_array_elements(v) x where x->>'supplier' = s));
  perform pg_temp.ck('list: single-schedule suppliers keep save_as = name, no label',
    not exists (select 1 from jsonb_array_elements(v) x where x->>'supplier' <> s and x->>'supplier' <> 'Biodynamic' and not (x->>'orphan')::boolean
                 and (x->>'save_as' is distinct from x->>'supplier' or x->>'schedule_label' is not null)));
  perform pg_temp.ck('list: every regular supplier still listed',
    (select count(distinct x->>'supplier') from jsonb_array_elements(v) x where not (x->>'orphan')::boolean) = (select count(*) from suppliers where not ad_hoc));

  -- upsert by label edits that schedule; by name edits the first, as before
  r := order_schedule_upsert('ZZT Multi (produce)', '{"order_target":"form B"}'::jsonb);
  perform pg_temp.ck('upsert by label: 200, right schedule returned and saved',
    (r->>'http')::int = 200 and r->'body'->'schedule'->>'schedule_key' = 'zzt multi b'
    and (select order_target from supplier_schedules where supplier_key = 'zzt multi b') = 'form B'
    and (select order_target from supplier_schedules where supplier_key = 'zzt multi a') is null, r::text);
  r := order_schedule_upsert(s, '{"order_target":"form A"}'::jsonb);
  perform pg_temp.ck('upsert by name: first schedule',
    (r->>'http')::int = 200 and r->'body'->'schedule'->>'schedule_key' = 'zzt multi a'
    and (select order_target from supplier_schedules where supplier_key = 'zzt multi a') = 'form A', r::text);

  -- other suppliers: same cards as before on every day of the next week
  perform pg_temp.ck('other suppliers: same supplier/day pairs as before',
    not exists ((select * from oms_before) except (select d::date, x.supplier from generate_series(date '2026-12-07', date '2026-12-13', interval '1 day') d,
      lateral order_due_today(d::date, d::date + time '06:00') x where x.supplier not in (s)))
    and not exists ((select d::date, x.supplier from generate_series(date '2026-12-07', date '2026-12-13', interval '1 day') d,
      lateral order_due_today(d::date, d::date + time '06:00') x where x.supplier not in (s, 'Biodynamic')) except (select * from oms_before)));
  perform pg_temp.ck('grants: service_role only',
    not exists (select 1 from pg_proc p where p.proname in ('order_due_today','order_schedule_list','order_schedule_upsert') and p.pronamespace = 'public'::regnamespace
                 and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute')
                      or not has_function_privilege('service_role', p.oid, 'execute'))));
end $T$;
do $R$ begin raise exception 'OMS-RESULTS %', (select jsonb_agg(jsonb_build_object('n', n, 'name', name, 'ok', ok, 'detail', detail) order by n) from oms_t); end $R$;
