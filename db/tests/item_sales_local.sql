\set ON_ERROR_STOP 1
-- Local check of 20270105_item_sales (throwaway PG 16, synthetic rows only).
do $$ begin create role anon; exception when duplicate_object then null; end $$;
do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
do $$ begin create role service_role; exception when duplicate_object then null; end $$;
create table public.stock_items (id bigint primary key, name text, count_unit text, department text);
create table public.square_sales_map (id bigserial primary key, square_variation_id text unique, square_item_name text, square_variation_name text,
  menu_item_id bigint, active boolean default true, retail_stock_item_id bigint);
create table public.square_orders (square_order_id text primary key, state text, created_at timestamptz, fetched_at timestamptz default now());
create table public.square_order_lines (square_order_id text, line_uid text, catalog_object_id text, item_name text, variation_name text,
  qty numeric, total_cents bigint, gross_sales_cents bigint, tax_cents bigint, discount_cents bigint, primary key (square_order_id, line_uid));
\ir ../migrations/20270105_item_sales.sql
\ir ../migrations/20270106_item_sales_gross_fix.sql
insert into public.stock_items values (1,'Test oats','each','Grocer'),(2,'Test jam','each','Grocer'),(3,'Unlinked thing','each','Gift');
insert into public.square_sales_map (square_variation_id, square_item_name, square_variation_name, retail_stock_item_id, active) values
  ('V1','Test oats','500g',1,true),('V2','Test oats','1kg',1,true),('V3','Test jam','',2,true),('V9','Old oats','2kg',1,false);
-- Melbourne "today" and days back
create function pg_temp.mel(days int, hh int) returns timestamptz language sql as $f$
  select (((now() at time zone 'Australia/Melbourne')::date - days)::timestamp + make_interval(hours => hh)) at time zone 'Australia/Melbourne' $f$;
insert into public.square_orders values ('o1','COMPLETED',pg_temp.mel(0,9)),('o2','COMPLETED',pg_temp.mel(6,23)),('o3','COMPLETED',pg_temp.mel(7,1)),
  ('o4','COMPLETED',pg_temp.mel(27,0)),('o5','COMPLETED',pg_temp.mel(28,23)),('o6','OPEN',pg_temp.mel(1,10)),('o7','COMPLETED',pg_temp.mel(2,10));
insert into public.square_order_lines values
  ('o1','a','V1','Test oats','500g',2,900,900,82,100),   -- today, discounted
  ('o1','b','V3','Test jam','',1,700,700,64,0),          -- other product
  ('o2','a','V2','Test oats','1kg',1,1500,1500,136,0),   -- 6 days ago, late evening: inside last 7
  ('o3','a','V1','Test oats','500g',3,1500,1500,136,0),  -- 7 days ago: outside last 7, inside 28
  ('o4','a','V1','Test oats','500g',1,500,500,45,0),     -- 27 days ago: inside 28
  ('o5','a','V1','Test oats','500g',5,2500,2500,227,0),  -- 28 days ago: outside 28
  ('o6','a','V1','Test oats','500g',9,4500,4500,409,0),  -- not completed: never counted
  ('o7','a','V9','Old oats','2kg',4,4000,4000,364,0);    -- inactive variation: never counted
\echo == owner (money)
select r->'last_7' last_7, r->'last_28' last_28, r->>'variations' vars, jsonb_array_length(r->'weeks') weeks, jsonb_array_length(r->'by_size') sizes
  from (select public.item_sales(1, true) r) x;
do $$ declare r jsonb := public.item_sales(1, true); s numeric; begin
  assert (r->'last_7'->>'units')::numeric = 3, 'last_7 units';
  assert (r->'last_7'->>'gross_cents')::bigint = 2500 and (r->'last_7'->>'discount_cents')::bigint = 100 and (r->'last_7'->>'net_cents')::bigint = 2400, 'last_7 money';
  assert (r->'last_28'->>'units')::numeric = 7, 'last_28 units';
  assert r->>'refunds_included' = 'false';
  select sum((w->>'units')::numeric) into s from jsonb_array_elements(r->'weeks') w;
  assert s >= 7 and s <= 12, 'weeks cover at least the last 28 days';
  assert (r->'weeks'->7->>'to')::date = (now() at time zone 'Australia/Melbourne')::date, 'current week ends today';
  assert jsonb_array_length(r->'by_size') = 2, 'two active sizes';
end $$;
\echo == staff (units only): no money key anywhere
do $$ declare r jsonb := public.item_sales(1, false); begin
  assert r::text !~ '(cents|orders)', 'money leaked: ' || r::text;
  assert (r->'last_28'->>'units')::numeric = 7;
end $$;
\echo == single size, unlinked, missing
select public.item_sales(2, true)->'by_size' single_size_by_size, public.item_sales(3, true) unlinked, public.item_sales(99, true) missing, public.item_sales(null, true) invalid;
\echo == privileges
set role anon;
\set ON_ERROR_STOP 0
select public.item_sales(1, true);
select public.item_sales_fig(array['V1'], current_date, current_date, true);
reset role;
\echo == re-run refused
begin;
\ir ../migrations/20270105_item_sales.sql
\ir ../migrations/20270106_item_sales_gross_fix.sql
rollback;
\set ON_ERROR_STOP 1
\ir ../rollback/20270105_item_sales_rollback.sql
select to_regprocedure('public.item_sales(bigint,boolean)') gone;
