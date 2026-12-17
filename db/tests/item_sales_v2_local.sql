\set ON_ERROR_STOP 1
-- Local check of 20270107_item_sales_v2 (throwaway PG 16, synthetic rows only). Run on an EMPTY database:
--   createdb is_v2 && psql -X -q -d is_v2 -f db/tests/item_sales_v2_local.sql
do $$ begin create role anon; exception when duplicate_object then null; end $$;
do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
do $$ begin create role service_role; exception when duplicate_object then null; end $$;
create table public.stock_items (id bigint primary key, name text, count_unit text, department text, inventory_mode text default 'scan',
  category text default 'Pantry', perishable_no_stock boolean default false);
create table public.square_sales_map (id bigserial primary key, square_variation_id text, square_item_name text, square_variation_name text,
  menu_item_id bigint, active boolean default true, retail_stock_item_id bigint, retail_units_base numeric);
create table public.square_orders (square_order_id text primary key, state text, created_at timestamptz, fetched_at timestamptz default now());
create table public.square_order_lines (square_order_id text, line_uid text, catalog_object_id text, item_name text, variation_name text,
  qty numeric, total_cents bigint, gross_sales_cents bigint, tax_cents bigint, discount_cents bigint, primary key (square_order_id, line_uid));
create table public.square_poll_log (id bigserial, ran_at timestamptz, status text, partial boolean default false, dry_run boolean default false);
create table public.invoice_lines (id bigserial, supplier text, invoice_date date, booked boolean, stock_item_id bigint);
create table public.supplier_schedules (supplier_key text, supplier_label text, lead_days numeric, delivery_days text[], schedule_confirmed_on date);
create table public.stub_target (id bigint primary key, unit text, balance numeric);
create function public.staff_waste_target(p bigint) returns jsonb language sql stable as
  $f$ select jsonb_build_object('variation','x','unit',unit,'balance',balance) from public.stub_target where id = p $f$;
create function public.order_supplier_name(p text) returns text language sql stable as $f$ select btrim(p) $f$;
\ir ../migrations/20270105_item_sales.sql
\ir ../migrations/20270106_item_sales_gross_fix.sql
\ir ../migrations/20270107_item_sales_v2.sql

create function pg_temp.mel(days int, hh int) returns timestamptz language sql as $f$
  select (((now() at time zone 'Australia/Melbourne')::date - days)::timestamp + make_interval(hours => hh)) at time zone 'Australia/Melbourne' $f$;
create function pg_temp.dy(days int) returns text language sql as $f$ select to_char((now() at time zone 'Australia/Melbourne')::date + days, 'Dy') $f$;

insert into public.stock_items values (1,'Test oats','each','Grocer','scan'),(2,'Test jam','each','Grocer','scan'),(3,'Cafe milk','each','Cafe','purchase_only'),
  (4,'New thing','each','Grocer','scan'),(5,'Relinked','each','Grocer','scan');
insert into public.square_sales_map (square_variation_id, square_item_name, square_variation_name, retail_stock_item_id, active, retail_units_base) values
  ('V1','Test oats','500g',1,true,1),('V9','Old oats','2kg',1,false,1),          -- V9 discontinued: still oats history
  ('V3','Test jam','',2,true,null),                                               -- no base units
  ('V4','Cafe milk','',3,true,1),
  ('V5','New thing','',4,true,1),
  ('V6','Relinked A','',5,true,1),('V6','Relinked B','',2,false,1);             -- V6 also linked to jam once: excluded from both
-- History starts 70 days ago. Oats: 2/day-ish pattern; jam and relinked lines too.
insert into public.square_orders select 'h'||d, 'COMPLETED', pg_temp.mel(d, 10) from generate_series(1, 70) d;
insert into public.square_orders values ('t0','COMPLETED',pg_temp.mel(0,9)),('open1','OPEN',pg_temp.mel(3,10));
insert into public.square_order_lines select 'h'||d, 'a', case when d % 10 = 0 then 'V9' else 'V1' end, 'Oats', '', 2, 1000, 1000, 91, 0 from generate_series(1, 56) d;
insert into public.square_order_lines select 'h'||d, 'b', 'V6', 'Rel', '', 1, 100, 100, 9, 0 from generate_series(1, 30) d;
insert into public.square_order_lines select 'h'||d, 'c', 'V3', 'Jam', '', 1, 500, 500, 45, 0 from generate_series(1, 30) d;
insert into public.square_order_lines values ('t0','a','V1','Oats','',3,1500,1500,136,0),('open1','a','V1','Oats','',50,1,1,0,0);
insert into public.stub_target values (1,'each',20),(2,'each',5);
insert into public.invoice_lines (supplier, invoice_date, booked, stock_item_id) values
  ('Dry Co', current_date - 10, true, 1), ('Dry Co', current_date - 40, true, 1), ('Other', current_date - 200, true, 1),
  ('Dry Co', current_date - 5, true, 2), ('Jam Co', current_date - 6, true, 2);
insert into public.supplier_schedules values ('dry co','Dry Co',1,array[pg_temp.dy(2), pg_temp.dy(5)], current_date - 3);

\echo == coverage: no poll -> unknown, never "today included"
do $$ declare r jsonb := public.item_sales(1, true); begin
  assert r->>'coverage' = 'unknown' and (r->>'today_included')::boolean = false, 'unknown coverage: ' || (r->>'coverage');
  assert 'coverage_not_ok' = any (array(select jsonb_array_elements_text(r->'estimate'->'reasons'))), 'estimate needs coverage';
  assert (r->'estimate'->>'days_left') is null and (r->'estimate'->>'suggested_qty') is null;
  raise notice 'pass: unknown coverage';
end $$;
insert into public.square_poll_log (ran_at, status) values (now() - interval '1 day', 'ok');
do $$ declare r jsonb := public.item_sales(1, true); begin
  assert r->>'coverage' = 'stale' and (r->>'today_included')::boolean = false, 'yesterday is stale and not today';
  raise notice 'pass: yesterday''s poll is not "today included"';
end $$;
insert into public.square_poll_log (ran_at, status, partial) values (now() - interval '5 minutes', 'ok', true), (now() - interval '2 minutes', 'error', false);
do $$ begin assert public.item_sales(1, true)->>'coverage' = 'stale', 'partial/error polls do not count'; raise notice 'pass: partial and failed polls ignored'; end $$;
insert into public.square_poll_log (ran_at, status) values (now() - interval '10 minutes', 'ok');

\echo == oats: discontinued size included once, estimates available
do $$ declare r jsonb := public.item_sales(1, true); e jsonb := r->'estimate'; begin
  assert r->>'coverage' = 'ok', 'coverage ok';
  assert (r->'history'->>'discontinued_included')::int = 1 and (r->'history'->>'relinked_excluded')::int = 0, 'history ' || (r->'history')::text;
  assert (r->'last_7'->>'units')::numeric = 15, 'last_7 = 6 days x 2 + today 3: ' || (r->'last_7'->>'units');   -- days 1..6 = 12, today 3
  assert (r->>'avg_weekly_units')::numeric = 14, 'avg weekly over 28 complete days: ' || (r->>'avg_weekly_units');
  assert (r->>'prev_avg_weekly_units')::numeric = 14 and (r->>'change_pct')::numeric = 0, 'prev period';
  assert jsonb_array_length(r->'by_size') = 2 and (r->'by_size'->1->>'discontinued')::boolean, 'sizes incl discontinued last';
  assert e->>'reasons' = '[]', 'no reasons: ' || (e->>'reasons');
  assert (e->>'daily_units')::numeric = 2 and (e->>'days_left')::numeric = 10, 'days left 20/2: ' || e::text;
  assert e->>'supplier' = 'Dry Co' and (e->>'order_available')::boolean, 'supplier';
  assert (e->>'covers_to')::date = (now() at time zone 'Australia/Melbourne')::date + 5, 'covers to the 2nd delivery';
  assert (e->>'suggested_qty')::numeric = 0, '2/day x 5 days = 10 < 20 on hand: ' || (e->>'suggested_qty');
  raise notice 'pass: oats estimate';
end $$;
update public.stub_target set balance = 4 where id = 1;
do $$ begin assert (public.item_sales(1, true)->'estimate'->>'suggested_qty')::numeric = 6, '10 needed - 4 = 6'; raise notice 'pass: suggested qty'; end $$;

\echo == review fixes: product history, mixed relinked sizes, fresh categories, missing lead time
-- 7: a scan Pantry item that otherwise qualifies, but its own sales only began 10 days ago (the store's began 70 days ago)
-- 8: one good size plus one size also linked to item 2: otherwise qualifies
-- 9: Produce scan item, 10: Meat & Seafood, 11: Dairy, 12: perishable_no_stock flag, 13: no category; all otherwise qualify
insert into public.stock_items (id, name, count_unit, department, inventory_mode, category, perishable_no_stock) values
  (7,'New jar','each','Grocer','scan','Pantry',false), (8,'Mixed sizes','each','Grocer','scan','Pantry',false),
  (9,'Test carrots','each','Grocer','scan','Produce',false), (10,'Test sausages','each','Grocer','scan','Meat & Seafood',false),
  (11,'Test yoghurt','each','Grocer','scan','Dairy',false), (12,'Test loaf','each','Grocer','scan','Pantry',true),
  (13,'Mystery','each','Grocer','scan',null,false);
insert into public.square_sales_map (square_variation_id, square_item_name, square_variation_name, retail_stock_item_id, active, retail_units_base)
  select 'W' || i, 'Item ' || i, '', i, true, 1 from generate_series(7, 13) i;
insert into public.square_sales_map (square_variation_id, square_item_name, square_variation_name, retail_stock_item_id, active, retail_units_base) values
  ('W8b','Mixed','big',8,true,1), ('W8b','Jam big','',2,false,1);
insert into public.square_order_lines select 'h'||d, 'w'||i, 'W'||i, 'x', '', 1, 100, 100, 9, 0
  from generate_series(1, 56) d, generate_series(8, 13) i;
insert into public.square_order_lines select 'h'||d, 'w7', 'W7', 'x', '', 1, 100, 100, 9, 0 from generate_series(1, 10) d;
insert into public.stub_target select i, 'each', 3 from generate_series(7, 13) i;
insert into public.invoice_lines (supplier, invoice_date, booked, stock_item_id) select 'Dry Co', current_date - 10, true, i from generate_series(7, 13) i;
do $$ declare r jsonb := public.item_sales(7, true); begin
  assert r->>'product_first_sale' = ((now() at time zone 'Australia/Melbourne')::date - 10)::text, 'product first sale ' || (r->>'product_first_sale');
  assert r->>'avg_weekly_units' is null and r->>'change_pct' is null and (r->>'comparison_available')::boolean = false, 'no average on 10 days';
  assert r->'estimate'->'reasons' ? 'history_short' and r->'estimate'->>'suggested_qty' is null and r->'estimate'->>'days_left' is null, 'est ' || (r->'estimate')::text;
  raise notice 'pass: product''s own history, not the store''s, gates average and estimate';
end $$;
do $$ declare r jsonb := public.item_sales(8, true); begin
  assert (r->'history'->>'relinked_excluded')::int = 1 and (r->'history'->>'incomplete')::boolean, 'mixed history';
  assert r->>'avg_weekly_units' is null and r->>'change_pct' is null, 'no average or comparison with a relinked size';
  assert r->'estimate'->'reasons' ? 'relinked_sizes' and r->'estimate'->>'days_left' is null and r->'estimate'->>'suggested_qty' is null, 'est ' || (r->'estimate')::text;
  raise notice 'pass: one good size + one relinked size gives no estimate or comparison';
end $$;
do $$ declare i int; r jsonb; begin
  for i in 9..12 loop
    r := public.item_sales(i, true);
    assert r->'estimate'->'reasons' ? 'manual_fresh', 'fresh ' || i || ' ' || (r->'estimate')::text;
    assert r->'estimate'->>'days_left' is null and r->'estimate'->>'suggested_qty' is null and (r->'estimate'->>'order_available')::boolean = false, 'fresh numbers ' || i;
    assert (r->>'avg_weekly_units')::numeric = 7, 'fresh items still show their sales average';
  end loop;
  r := public.item_sales(13, true);
  assert r->'estimate'->'reasons' ? 'category_unknown' and r->'estimate'->>'suggested_qty' is null, 'no category ' || (r->'estimate')::text;
  raise notice 'pass: produce, meat, dairy, perishable and uncategorised items never get an estimate';
end $$;
update public.supplier_schedules set lead_days = null;
do $$ declare e jsonb := public.item_sales(1, true)->'estimate'; begin
  assert e->'reasons' ? 'lead_time_unknown' and e->>'suggested_qty' is null and e->>'next_delivery' is null, 'lead ' || e::text;
  assert (e->>'days_left_available')::boolean and (e->>'days_left')::numeric = 2, 'days left still fine without a lead time';
  raise notice 'pass: missing lead time blocks the order, never assumed as 1 day';
end $$;
update public.supplier_schedules set lead_days = 1;
\echo == open orders never counted; money unchanged; staff gets no money and no estimate
do $$ declare r jsonb := public.item_sales(1, false); begin
  assert r::text !~ '(cents|orders|estimate|suggested)', 'staff leak: ' || r::text;
  assert (public.item_sales(1, true)->'last_7'->>'gross_cents')::bigint = 7500, 'money';
  raise notice 'pass: staff units only';
end $$;
\echo == weeks before history are null, not 0
do $$ declare r jsonb := public.item_sales(4, true); begin
  assert (r->'weeks'->7->>'units')::numeric = 0 and r->'weeks'->7->>'no_data' is null, 'covered week is a real 0';
  raise notice 'pass: covered zero is 0';
end $$;
delete from public.square_order_lines where square_order_id in (select square_order_id from public.square_orders where created_at < pg_temp.mel(20, 0));
delete from public.square_orders where created_at < pg_temp.mel(20, 0);
do $$ declare r jsonb := public.item_sales(1, true); begin
  assert r->'weeks'->0->>'units' is null and (r->'weeks'->0->>'no_data')::boolean, 'week 0 has no data: ' || (r->'weeks'->0)::text;
  assert (r->'history'->>'incomplete')::boolean, 'flagged incomplete';
  assert r->>'avg_weekly_units' is null and r->>'change_pct' is null, 'no average without 28 covered days';
  assert 'history_short' = any (array(select jsonb_array_elements_text(r->'estimate'->'reasons')));
  raise notice 'pass: short history';
end $$;
\echo == unreliable inputs explain themselves
do $$ declare e jsonb := public.item_sales(2, true)->'estimate'; begin
  assert e->'reasons' @> '["units_unknown","supplier_unknown"]', 'jam reasons ' || (e->'reasons')::text;
  assert (e->>'days_left_available')::boolean = false and e->>'suggested_qty' is null;
  raise notice 'pass: jam reasons';
end $$;
do $$ declare e jsonb := public.item_sales(3, true)->'estimate'; begin
  assert e->'reasons' @> '["purchase_only","stock_unreliable"]', 'purchase only ' || (e->'reasons')::text;
  raise notice 'pass: purchase-only';
end $$;
do $$ declare r jsonb := public.item_sales(5, true); begin
  assert r->>'linked' = 'false' and (r->'history'->>'relinked_excluded')::int = 1, 'relinked excluded: ' || r::text;
  raise notice 'pass: relinked variation excluded';
end $$;
update public.supplier_schedules set schedule_confirmed_on = null;
do $$ begin assert public.item_sales(1, true)->'estimate'->'reasons' ? 'schedule_unconfirmed'; raise notice 'pass: unconfirmed schedule'; end $$;

\echo == privileges
set role anon;
\set ON_ERROR_STOP 0
select public.item_sales(1, true);
select public.item_sales_vars(1);
reset role;
\echo == re-run refused
begin;
\ir ../migrations/20270107_item_sales_v2.sql
rollback;
\set ON_ERROR_STOP 1
\ir ../rollback/20270107_item_sales_v2_rollback.sql
do $$ begin
  assert to_regprocedure('public.item_sales_vars(bigint)') is null and public.item_sales(1, true) ? 'data_to'
     and not public.item_sales(1, true) ? 'estimate', 'rolled back to v1';
  raise notice 'pass: rollback restores v1';
end $$;
\ir ../migrations/20270107_item_sales_v2.sql
do $$ begin assert public.item_sales(1, true) ? 'estimate'; raise notice 'pass: re-applies after rollback'; end $$;
