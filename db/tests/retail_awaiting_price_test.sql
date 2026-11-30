-- Test for migrations/20261130_retail_awaiting_price.sql (30 Nov 2026).
-- Run on an ISOLATED copy of the schema only (e.g. a database made from the retail-lines test base, see
-- tests/run_retail_lines_local.sh), never on production: it applies the migration and inserts synthetic rows.
-- Usage: psql -v ON_ERROR_STOP=1 -d <scratch db> -f db/tests/retail_awaiting_price_test.sql   (all in one transaction, rolled back)
begin;
\ir ../migrations/20261130_retail_awaiting_price.sql
\ir ../migrations/20261130_retail_awaiting_price_02_no_meat.sql

create temp table t_res (name text, ok boolean);
create or replace function pg_temp.chk(p_name text, p_ok boolean) returns void language sql as
$$ insert into t_res values (p_name, coalesce(p_ok, false)) $$;

insert into stock_items (id, name, department, count_unit, is_active, archived) overriding system value values
 (990001, 'RAP A sync no price',           'Grocer',     'each', true,  false),
 (990002, 'RAP B snapshot priced',         'Grocer',     'each', true,  false),
 (990003, 'RAP C snapshot now variable',   'Gift Store', 'each', true,  false),
 (990004, 'RAP D sales-map priced',        'Grocer',     'each', true,  false),
 (990005, 'RAP E inactive sales map',      'Garden',     'each', true,  false),
 (990006, 'RAP F no link',                 'Grocer',     'each', true,  false),
 (990007, 'RAP G old delivery',            'Grocer',     'each', true,  false),
 (990008, 'RAP H cafe',                    'Cafe',       'each', true,  false),
 (990009, 'RAP I archived in Square',      'Grocer',     'each', true,  false),
 (990010, 'RAP J new-stock awaiting',      'Grocer',     'each', true,  false),
 (990011, 'RAP K inactive item',           'Grocer',     'each', false, false),
 (990012, 'RAP L part price linked',       'Grocer',     'each', true,  false),
 (990013, 'RAP M return only',             'Grocer',     'each', true,  false),
 (990014, 'RAP N first delivery long ago', 'Grocer',     'each', true,  false),
 (990015, 'RAP O not yet in either copy',  'Grocer',     'each', true,  false),
 (990016, 'RAP P stale 10-minute row',     'Grocer',     'each', true,  false);
insert into stock_items (id, name, department, count_unit, is_active, archived, category) overriding system value values
 (990017, 'RAP Q meat by stock category',  'Grocer', 'kg',   true, false, 'Meat & Seafood'),
 (990018, 'RAP R meat by Square category', 'Grocer', 'each', true, false, 'Pantry'),
 (990019, 'RAP S meat by Square root',     'Grocer', 'each', true, false, null),
 (990020, 'RAP T unlinked meat',           'Grocer', 'kg',   true, false, 'Meat & Seafood');
insert into square_categories (square_category_id, name) values ('RAPCATMEAT', 'Meat & Seafood'), ('RAPCATROOT', 'Meat & Seafood');
insert into square_categories (square_category_id, name, root_id) values ('RAPCATSUB', 'Sausages', 'RAPCATROOT');
insert into square_variation_identity (variation_id, item_name, variation_name, price, live, is_archived, reporting_category_id) values
 ('RAPVARQ0000000000000000Q', 'RAP Q item', 'Regular', null, true, false, null),
 ('RAPVARR0000000000000000R', 'RAP R item', 'Regular', null, true, false, 'RAPCATMEAT'),
 ('RAPVARS0000000000000000S', 'RAP S item', 'Regular', null, true, false, 'RAPCATSUB');
insert into square_sync_map (stock_item_id, square_variation_id) values
 (990017, 'RAPVARQ0000000000000000Q'), (990018, 'RAPVARR0000000000000000R'), (990019, 'RAPVARS0000000000000000S');

insert into square_variation_identity (variation_id, item_name, variation_name, price, live, is_archived) values
 ('RAPVARA0000000000000000A', 'RAP A item', 'Regular', null, true, false),
 ('RAPVARB0000000000000000B', 'RAP B item', '',        null, true, false),
 ('RAPVARC0000000000000000C', 'RAP C item', 'Blue',    5.50, true, false),
 ('RAPVARD0000000000000000D', 'RAP D item', 'Regular', 9.00, true, false),
 ('RAPVARI0000000000000000I', 'RAP I item', 'Regular', null, true, true),
 ('RAPVARJ0000000000000000J', 'RAP J item', 'Regular', null, true, false),
 ('RAPVARL0000000000000000L', 'RAP L item', 'Half',    3.20, true, false),
 ('RAPVARN0000000000000000N', 'RAP N item', 'Regular', null, true, false);
insert into square_variation_identity (variation_id, item_name, variation_name, price, live, is_archived, synced_at) values
 ('RAPVARP0000000000000000P', 'RAP P item', 'Regular', 7.00, true, false, now());
insert into square_price_snapshot (square_variation_id, price_cents, captured_at) values
 ('RAPVARB0000000000000000B', 550, now()),
 ('RAPVARC0000000000000000C', null, now()),
 ('RAPVARP0000000000000000P', null, now() - interval '5 days');

insert into square_sync_map (stock_item_id, square_variation_id) values
 (990001, 'RAPVARA0000000000000000A'), (990002, 'RAPVARB0000000000000000B'), (990003, 'RAPVARC0000000000000000C'),
 (990009, 'RAPVARI0000000000000000I'), (990010, 'RAPVARJ0000000000000000J'), (990014, 'RAPVARN0000000000000000N'),
 (990015, 'RAPVARO0000000000000000O'), (990016, 'RAPVARP0000000000000000P');
insert into square_sales_map (id, square_variation_id, active, retail_stock_item_id, price_source) overriding system value values
 (990001, 'RAPVARD0000000000000000D', true,  990004, true),
 (990002, 'RAPVARE0000000000000000E', false, 990005, true);
insert into retail_part_variation_price (square_variation_id, stock_item_id, price) values ('RAPVARL0000000000000000L', 990012, 3.20);

insert into stock_ledger (stock_item_id, qty_base, movement_type, occurred_at)
select id, 6, 'delivery', now() - interval '3 days' from stock_items where id between 990001 and 990020 and id not in (990007, 990013);
insert into stock_ledger (stock_item_id, qty_base, movement_type, occurred_at) values
 (990007, 6, 'delivery', now() - interval '70 days'),
 (990013, -2, 'delivery', now() - interval '2 days'),
 (990014, 6, 'delivery', now() - interval '90 days');

insert into invoice_lines (source_id, line_no, supplier, invoice_date, description, unit, unit_price_ex_gst, booked, stock_item_id) values
 ('rap-test-1', 1, 'Old Supplier', current_date - 30, 'RAP F', 'ea',  4.00, true, 990006),
 ('rap-test-2', 1, 'New Supplier', current_date - 3,  'RAP F', 'ctn', 48.00, true, 990006);

insert into delivery_receipts (id, source_id, supplier, department, is_fixture) values ('00000000-0000-4000-8000-00000000e910', 'rap-test', 'S', 'Grocer', false);
insert into new_stock_lines (receipt_id, line_no, input, status, stock_item_id, square_variation_id, awaiting_price)
values ('00000000-0000-4000-8000-00000000e910', 1, '{}', 'created', 990010, 'RAPVARJ0000000000000000J', true);

create temp table t_v as select * from v_retail_awaiting_price where stock_item_id between 990001 and 990020;
select pg_temp.chk('A sync-linked, live, no price -> no_price',
  (select state = 'no_price' and square_item = 'RAP A item' from t_v where stock_item_id = 990001));
select pg_temp.chk('B priced in the 10-minute copy -> not listed', not exists (select 1 from t_v where stock_item_id = 990002));
select pg_temp.chk('C 10-minute copy says no price (overrides older overnight price) -> no_price',
  (select state = 'no_price' and square_variation = 'Blue' from t_v where stock_item_id = 990003));
select pg_temp.chk('D priced via active price-source sales map -> not listed', not exists (select 1 from t_v where stock_item_id = 990004));
select pg_temp.chk('E only an inactive sales map -> not_in_square', (select state = 'not_in_square' from t_v where stock_item_id = 990005));
select pg_temp.chk('F no link -> not_in_square, latest invoice supplier and cost',
  (select state = 'not_in_square' and supplier = 'New Supplier' and last_cost_ex = 48.00 and last_unit = 'ctn' and last_invoice_date = current_date - 3
     from t_v where stock_item_id = 990006));
select pg_temp.chk('G last delivery over 60 days ago -> not listed', not exists (select 1 from t_v where stock_item_id = 990007));
select pg_temp.chk('H Cafe department -> not listed', not exists (select 1 from t_v where stock_item_id = 990008));
select pg_temp.chk('I archived in Square -> not listed', not exists (select 1 from t_v where stock_item_id = 990009));
select pg_temp.chk('J already on the new-stock awaiting list -> not listed twice', not exists (select 1 from t_v where stock_item_id = 990010)
   and exists (select 1 from v_new_stock_awaiting_price where square_variation_id = 'RAPVARJ0000000000000000J'));
select pg_temp.chk('K inactive stock item -> not listed', not exists (select 1 from t_v where stock_item_id = 990011));
select pg_temp.chk('L priced produce part link -> not listed', not exists (select 1 from t_v where stock_item_id = 990012));
select pg_temp.chk('M only a negative delivery row -> not listed', not exists (select 1 from t_v where stock_item_id = 990013));
select pg_temp.chk('N first_delivery is the earliest ever, last_delivery the latest',
  (select first_delivery = ((now() - interval '90 days') at time zone 'Australia/Melbourne')::date
      and last_delivery = ((now() - interval '3 days') at time zone 'Australia/Melbourne')::date from t_v where stock_item_id = 990014));
select pg_temp.chk('O linked variation in neither Square copy -> not listed (cannot tell yet)', not exists (select 1 from t_v where stock_item_id = 990015));
select pg_temp.chk('P 10-minute row older than the overnight price -> overnight price wins, not listed', not exists (select 1 from t_v where stock_item_id = 990016));
select pg_temp.chk('Q meat by Supabase category -> not listed', not exists (select 1 from t_v where stock_item_id = 990017));
select pg_temp.chk('R meat by Square reporting category -> not listed', not exists (select 1 from t_v where stock_item_id = 990018));
select pg_temp.chk('S meat by Square root category -> not listed', not exists (select 1 from t_v where stock_item_id = 990019));
select pg_temp.chk('T unlinked meat -> not listed', not exists (select 1 from t_v where stock_item_id = 990020));
select pg_temp.chk('exactly 5 rows (A C E F N)', (select count(*) = 5 from t_v));
select pg_temp.chk('anon cannot read the view', not has_table_privilege('anon', 'public.v_retail_awaiting_price', 'select'));
select pg_temp.chk('authenticated cannot read the view', not has_table_privilege('authenticated', 'public.v_retail_awaiting_price', 'select'));
select pg_temp.chk('service_role can read the view', has_table_privilege('service_role', 'public.v_retail_awaiting_price', 'select'));
select pg_temp.chk('anon and authenticated hold no privilege of any kind', not exists (
  select 1 from pg_class c, aclexplode(c.relacl) a where c.oid = 'public.v_retail_awaiting_price'::regclass
     and a.grantee in ('anon'::regrole, 'authenticated'::regrole)));
select pg_temp.chk('service_role holds only select', (select array_agg(distinct a.privilege_type) = array['SELECT'] from pg_class c, aclexplode(c.relacl) a
   where c.oid = 'public.v_retail_awaiting_price'::regclass and a.grantee = 'service_role'::regrole));
-- owner-rights view (as v_new_stock_awaiting_price): service_role reads it without rights on the underlying tables
revoke select on square_variation_identity from service_role;
set local role service_role;
create temp table t_svc as select count(*) n from v_retail_awaiting_price;
reset role;
select pg_temp.chk('service_role query works', (select n >= 5 from t_svc));
\ir ../rollback/20261130_retail_awaiting_price_02_rollback.sql
select pg_temp.chk('rev 2 rollback restores rev 1 (meat listed again)', (select count(*) = 4 from v_retail_awaiting_price where stock_item_id in (990017, 990018, 990019, 990020)));
select pg_temp.chk('rev 2 rollback keeps grants', has_table_privilege('service_role', 'public.v_retail_awaiting_price', 'select') and not has_table_privilege('anon', 'public.v_retail_awaiting_price', 'select'));
\ir ../rollback/20261130_retail_awaiting_price_rollback.sql
select pg_temp.chk('rollback drops the view', to_regclass('public.v_retail_awaiting_price') is null);

select format('%s %s', case when ok then 'PASS' else 'FAIL' end, name) from t_res;
select format('%s passed, %s failed', count(*) filter (where ok), count(*) filter (where not ok)) from t_res;
rollback;
