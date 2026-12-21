-- Local test for the 21 Dec 2026 data-review migrations (20270118, 20270119, 20270120) and their rollbacks.
-- Run by db/tests/data_review_local.sh on a throwaway PostgreSQL 16+ database. Synthetic data only.
\set ON_ERROR_STOP on
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role; end if;
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
end $$;
create schema reporting;
create table function_backup (id serial primary key, label text, fn_name text, signature text, definition text, captured_at timestamptz default now());

-- ---------- fixtures: labour
create table deputy_sync_runs (id bigserial primary key, from_date date, to_date date, started_at timestamptz default now(), finished_at timestamptz,
  status text, message text, fetched int, approved int, daily_rows int);
create table labour_shifts_api (deputy_id bigint primary key, employee_id bigint, employee_name text, operational_unit_id bigint, area text,
  cal_date date, start_time timestamptz, end_time timestamptz, total_time numeric, total_time_inv numeric, cost numeric, is_leave bool,
  discarded bool, is_in_progress bool, time_approved bool, pay_rule_approved bool, deputy_modified timestamptz, fetched_at timestamptz default now());
create table labour_daily_api (cal_date date, area text, hours numeric, cost numeric, updated_at timestamptz default now(), primary key (cal_date, area));
create table labour_daily (cal_date date, area text, hours numeric, cost numeric, updated_at timestamptz default now(), primary key (cal_date, area));
create table fake_deputy (j jsonb);
create function deputy_query_all(p_obj text, p_q jsonb) returns jsonb language sql as $$
  select case p_obj when 'Timesheet' then jsonb_build_object('status', 200, 'rows', (select j from fake_deputy))
    when 'Employee' then '{"status":200,"rows":[{"Id":"1","DisplayName":"A"}]}'::jsonb
    else '{"status":200,"rows":[{"Id":"5","OperationalUnitName":"Cafe"},{"Id":"6","OperationalUnitName":"Kitchen"}]}'::jsonb end $$;
-- the live function's structure (21 Dec 2026), trimmed to the parts the migration touches and relies on
CREATE OR REPLACE FUNCTION public.sync_deputy_labour(p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_today date := (now() at time zone 'Australia/Melbourne')::date;
  v_from date := coalesce(p_from, v_today - 14);
  v_to   date := coalesce(p_to, v_today - 1);
  v_run bigint; v_ts jsonb; v_fetched int; v_approved int; v_daily int;
begin
  insert into deputy_sync_runs (from_date, to_date) values (v_from, v_to) returning id into v_run;
  v_ts := deputy_query_all('Timesheet', '{}');
  v_fetched := jsonb_array_length(v_ts->'rows');
  delete from labour_shifts_api where cal_date between v_from and v_to;
  insert into labour_shifts_api (deputy_id, area, cal_date, total_time, cost, is_leave, discarded, is_in_progress, time_approved)
  select (t->>'Id')::bigint, t->>'Area', (t->>'Date')::date, (t->>'TotalTime')::numeric, (t->>'Cost')::numeric,
         coalesce((t->>'IsLeave')::bool, false), coalesce((t->>'Discarded')::bool, false), coalesce((t->>'IsInProgress')::bool, false), (t->>'TimeApproved')::bool
    from jsonb_array_elements(v_ts->'rows') t where (t->>'Date')::date between v_from and v_to;
  select count(*) into v_approved from labour_shifts_api where cal_date between v_from and v_to and time_approved;

  delete from labour_daily_api where cal_date between v_from and v_to;
  insert into labour_daily_api (cal_date, area, hours, cost)
  select cal_date, coalesce(area, 'Unassigned'), round(sum(coalesce(total_time,0)), 2), round(sum(coalesce(cost,0)), 2)
    from labour_shifts_api
   where cal_date between v_from and v_to
     and time_approved and not discarded and not is_leave and not is_in_progress
   group by 1, 2;
  get diagnostics v_daily = row_count;

  update deputy_sync_runs set finished_at = now(), status = 'ok', fetched = v_fetched, approved = v_approved, daily_rows = v_daily where id = v_run;
  return jsonb_build_object('run', v_run, 'status', 'ok');
end
$function$;

-- ---------- fixtures: forecast
create table stock_items (id bigint primary key, name text, department text, category text, is_active bool default true, archived bool default false,
  grams_per_count_unit numeric default 1);
create table forecast_snapshot (snapshot_date date, stock_item_id bigint, cal_date date, forecast_units numeric,
  horizon_days int generated always as (cal_date - snapshot_date) stored, primary key (snapshot_date, stock_item_id, cal_date));
create view v_item_forecast as select si.id stock_item_id, d::date cal_date, 1.0 forecast_units
  from stock_items si cross join generate_series(current_date, current_date + 20, '1 day') d;
CREATE OR REPLACE FUNCTION public.snapshot_forecast()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_n integer; v_today date;
begin
  v_today := (now() at time zone 'Australia/Melbourne')::date;
  insert into forecast_snapshot (snapshot_date, stock_item_id, cal_date, forecast_units)
  select v_today, f.stock_item_id, f.cal_date, f.forecast_units
    from v_item_forecast f
   where f.cal_date >= v_today
     and f.cal_date <  v_today + 14
  on conflict (snapshot_date, stock_item_id, cal_date) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $function$;

-- ---------- fixtures: owner attention sources
create table supplier_claims (supplier text, description text, kind text, reported_at timestamptz, status text);
create table delivery_tasks (supplier text, info jsonb, kind text, created_at timestamptz, status text);
create table retail_price_proposal (id bigserial, stock_item_id bigint, detected_at timestamptz, status text);
create table square_poll_log (ran_at timestamptz, status text, partial bool, dry_run bool);
create table stock_ledger (stock_item_id bigint, qty_base numeric, movement_type text, occurred_at timestamptz);
create table square_orders (square_order_id text, state text, created_at timestamptz);
create table square_order_lines (square_order_id text, total_cents bigint);
create view v_pipeline_health as select 'x'::text check_name, 'ok'::text status, ''::text detail;
create function delivery_aged_jobs(p_days int, p_now timestamptz) returns jsonb language sql as $$ select '{"jobs":[],"total":0}'::jsonb $$;
create table costing_settings (id int, cost_change_alert_pct numeric);
insert into costing_settings values (1, 5);
create table supplier_prices (id bigserial, stock_item_id bigint, supplier text, pack_grams numeric, pack_cost numeric, effective_from date,
  is_preferred bool default true, needs_review bool default false);
create table retail_price_history (stock_item_id bigint, changed_at timestamptz);
create table reporting.item_margin_28d (department text, item text, units numeric, revenue_ex_gst numeric, theoretical_cogs numeric,
  cogs_pct numeric, target_cogs_pct numeric, over_target bool);

-- ================= 20270118 labour =================
insert into labour_daily values (current_date - 4, 'Cafe', 1, 10, now() - interval '9 days'),       -- will be replaced (all approved)
                                (current_date - 3, 'Cafe', 2, 20, now() - interval '9 days'),       -- kept (one unapproved shift)
                                (current_date - 2, 'Cafe', 3, 30, now() - interval '9 days');       -- kept (no Deputy shifts)
insert into fake_deputy values ((
  '[{"Id":1,"Area":"Cafe","Date":"' || (current_date - 4) || '","TotalTime":5,"Cost":150,"TimeApproved":true},
    {"Id":2,"Area":"Kitchen","Date":"' || (current_date - 4) || '","TotalTime":4,"Cost":120,"TimeApproved":true},
    {"Id":3,"Area":"Cafe","Date":"' || (current_date - 4) || '","TotalTime":8,"Cost":0,"IsLeave":true,"TimeApproved":false},
    {"Id":4,"Area":"Cafe","Date":"' || (current_date - 3) || '","TotalTime":6,"Cost":180,"TimeApproved":true},
    {"Id":5,"Area":"Cafe","Date":"' || (current_date - 3) || '","TotalTime":6,"Cost":180,"TimeApproved":false}]')::jsonb);
\i db/migrations/20270118_labour_live_deputy.sql
\i db/migrations/20270118_labour_live_deputy.sql
select sync_deputy_labour(current_date - 6, current_date - 1);
do $$ begin
  assert (select count(*) from function_backup where label = 'pre-labour-live-deputy-2026-12-21') = 1, 'one backup';
  assert (select array_agg(area || ':' || cost::int order by area) from labour_daily where cal_date = current_date - 4) = '{Cafe:150,Kitchen:120}', 'approved day copied, leave ignored';
  assert (select cost from labour_daily where cal_date = current_date - 3) = 20, 'half-approved day untouched';
  assert (select cost from labour_daily where cal_date = current_date - 2) = 30, 'day without Deputy shifts untouched';
  assert (select count(*) from labour_daily) = 4, 'no extra rows';
  raise notice 'labour: ok';
end $$;
-- the unapproved shift gets approved -> the day is copied on the next run
update fake_deputy set j = jsonb_set(j, '{4,TimeApproved}', 'true');
select sync_deputy_labour(current_date - 6, current_date - 1);
do $$ begin
  assert (select cost from labour_daily where cal_date = current_date - 3) = 360, 'fully approved day now copied';
  raise notice 'labour after approval: ok';
end $$;
\i db/rollback/20270118_labour_live_deputy_rollback.sql
\i db/rollback/20270118_labour_live_deputy_rollback.sql
update fake_deputy set j = jsonb_set(j, '{0,Cost}', '999');
select sync_deputy_labour(current_date - 6, current_date - 1);
do $$ begin
  assert position('labour-live-deputy' in pg_get_functiondef('public.sync_deputy_labour(date,date)'::regprocedure)) = 0, 'rolled back';
  assert (select cost from labour_daily where cal_date = current_date - 4 and area = 'Cafe') = 150, 'after rollback labour_daily is not written';
  assert (select cost from labour_daily_api where cal_date = current_date - 4 and area = 'Cafe') = 999, 'api table still written';
  raise notice 'labour rollback: ok';
end $$;

-- ================= 20270119 forecast =================
insert into stock_items (id, name, department, category) values (1, 'Oats', 'Grocer', 'Pantry'), (2, 'Pot', 'Garden', 'Pots'), (3, 'Candle', 'Gift Store', 'Gifts');
select snapshot_forecast();
\i db/migrations/20270119_forecast_trim_garden_gift.sql
do $$ begin
  assert (select count(*) from forecast_snapshot) = 14 and (select count(distinct stock_item_id) from forecast_snapshot) = 1, 'garden/gift rows deleted, grocer kept';
end $$;
delete from forecast_snapshot;
select snapshot_forecast();
\i db/migrations/20270119_forecast_trim_garden_gift.sql
do $$ begin
  assert (select count(*) from forecast_snapshot) = 14 and (select min(stock_item_id) from forecast_snapshot) = 1, 'only grocer snapshotted';
  assert (select count(*) from function_backup where label = 'pre-forecast-trim-2026-12-21') = 1, 'one backup';
  raise notice 'forecast: ok';
end $$;
\i db/rollback/20270119_forecast_trim_garden_gift_rollback.sql
delete from forecast_snapshot;
select snapshot_forecast();
do $$ begin
  assert (select count(*) from forecast_snapshot) = 42, 'rollback snapshots all departments again';
  raise notice 'forecast rollback: ok';
end $$;

-- ================= 20270120 owner attention =================
\i db/migrations/20270108_owner_attention.sql
insert into stock_items (id, name, department, category) values
  (10, 'Pasta', 'Grocer', 'Pantry'), (11, 'Repriced', 'Grocer', 'Pantry'), (12, 'Proposed', 'Grocer', 'Pantry'), (13, 'Apples', 'Grocer', 'Produce'),
  (14, 'Small rise', 'Grocer', 'Pantry'), (15, 'Unit mixup', 'Grocer', 'Pantry'), (16, 'Not preferred', 'Grocer', 'Pantry'),
  (17, 'Superseded only', 'Gift Store', 'Gifts'), (18, 'Mince', 'Grocer', 'Meat & Seafood'), (19, 'Old rise', 'Grocer', 'Pantry'), (20, 'Archived', 'Grocer', 'Pantry');
update stock_items set archived = true where id = 20;
insert into supplier_prices (stock_item_id, supplier, pack_grams, pack_cost, effective_from, is_preferred)
select i, 'Sup', 400, 4.75, date '2026-09-01', i <> 16 from generate_series(10, 20) i;
insert into supplier_prices (stock_item_id, supplier, pack_grams, pack_cost, effective_from, is_preferred) values
  (10, 'Sup', 400, 5.59, current_date - 40, true), (11, 'Sup', 400, 5.59, current_date - 40, true), (12, 'Sup', 400, 5.59, current_date - 40, true),
  (13, 'Sup', 400, 5.59, current_date - 40, true), (14, 'Sup', 400, 4.90, current_date - 40, true), (15, 'Sup', 400, 47.5, current_date - 40, true),
  (16, 'Sup', 400, 5.59, current_date - 40, false), (17, 'Sup', 400, 7.00, current_date - 10, true), (18, 'Sup', 400, 5.59, current_date - 40, true),
  (19, 'Sup', 400, 5.59, current_date - 120, true), (20, 'Sup', 400, 5.59, current_date - 40, true);
insert into retail_price_history values (11, now() - interval '5 days'), (10, now() - interval '60 days');
insert into retail_price_proposal (stock_item_id, detected_at, status) values (12, now() - interval '39 days', 'pending'), (17, now(), 'superseded');
insert into reporting.item_margin_28d values
  ('Cafe', 'Egg & Bacon Roll', 179, 2847.90, 1148.61, 40.3, 25, true),
  ('Cafe', 'Mediterranean Toastie', 62, 884.53, 474.57, 53.7, 25, true),
  ('Cafe', 'Rare dish', 3, 60, 30, 50, 25, true),
  ('Cafe', 'Fine dish', 100, 1000, 200, 20, 25, false),
  ('Grocer', 'Capsicum', 5, 30, 43, 141, 70, true);
\i db/migrations/20270120_owner_attention_costs_cafe.sql
do $$ declare a jsonb := owner_attention('2026-12-21 12:00+11'); b jsonb := owner_attention('2027-01-03 10:00+11'); begin
  assert (select array_agg(k order by k) from jsonb_object_keys(a) k) = '{as_of,automations,cafe,claims,costs,ok,overdue,pricing,unusual}', 'keys';
  assert a->'costs'->>'count' = '2', 'costs count ' || (a->'costs')::text;
  assert (select array_agg(x->>'what' order by x->>'what') from jsonb_array_elements(a->'costs'->'items') x) = '{Pasta,"Superseded only"}', 'costs items';
  assert a->'costs'->'items'->0->>'what' = 'Superseded only' and (a->'costs'->'items'->0->>'detail') like 'Pack cost $4.75 to $7.00 (+47%) from %. Shelf price not changed since.', 'biggest rise first, wording';
  assert a->'cafe' = '{"state":"ok","count":0,"items":[],"next_review":"2027-01-01"}'::jsonb, 'cafe quiet after the 7th ' || (a->'cafe')::text;
  assert b->'cafe'->>'state' = 'attention' and b->'cafe'->>'count' = '2', 'cafe review week ' || (b->'cafe')::text;
  assert b->'cafe'->'items'->0->>'what' = 'Egg & Bacon Roll', 'biggest shortfall first';
  assert b->'cafe'->'items'->0->>'detail' = 'Sells ~$17.50, cost 40% vs 25% target. About $437 short in 28 days (179 sold). On target at ~$28.30.', b->'cafe'->'items'->0->>'detail';
  assert b->'cafe'->'items'->1->>'detail' like '%Check the recipe cost first.', 'cost at 2x target flagged';
  assert a->'pricing'->>'engine_pending_over_3_days' = '1' and a->'claims'->>'state' = 'ok', 'old sections unchanged';
  raise notice 'owner attention v2: ok';
end $$;
-- a broken source reads as unavailable, not clear
alter table supplier_prices rename to supplier_prices_x;
do $$ begin
  assert owner_attention('2026-12-21 12:00+11')->'costs'->>'state' = 'unavailable', 'costs unavailable';
  raise notice 'owner attention unavailable: ok';
end $$;
alter table supplier_prices_x rename to supplier_prices;
do $$ begin
  assert has_function_privilege('service_role', 'public.owner_attention(timestamptz)', 'execute');
  assert not has_function_privilege('anon', 'public.owner_attention(timestamptz)', 'execute');
  assert not has_function_privilege('authenticated', 'public.owner_attention(timestamptz)', 'execute');
end $$;
\i db/rollback/20270120_owner_attention_costs_cafe_rollback.sql
do $$ begin
  assert (select md5(prosrc) from pg_proc where oid = 'public.owner_attention(timestamptz)'::regprocedure) = 'e538f891397729327c17359b33e6a34f', 'rollback restores 20270108 byte for byte';
  assert not (owner_attention() ? 'costs'), 'no costs after rollback';
  raise notice 'owner attention rollback: ok';
end $$;
\i db/rollback/20270120_owner_attention_costs_cafe_rollback.sql
\echo ALL DATA REVIEW CHECKS PASSED
