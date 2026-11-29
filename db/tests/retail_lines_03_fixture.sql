-- retail_lines_03 tests: COMMITTED fixtures for the isolated test database only (db/tests/run_retail_lines_local.sh).
-- Never run against production. Synthetic data; one sibling group (L1, L2 = same supplier + identical description on two
-- invoices) and one unrelated line (L3). Also installs a TEST-ONLY delay hook: delivery_retail_line_ok sleeps for
-- current_setting('rl.delay') seconds, so a session can hold its locks long enough for another to overlap it.
insert into suppliers (name) select 'RL3 Test Supplier' where not exists (select 1 from suppliers where name = 'RL3 Test Supplier');
do $$
declare a bigint; base12 text := '930000000101'; inner13 text; carton text;
begin
  inner13 := delivery_gtin_inner('1' || base12 || '0');
  for i in 0..9 loop if delivery_gtin_ok('1' || base12 || i) then carton := '1' || base12 || i; end if; end loop;
  insert into stock_items (name, department, count_unit, grams_per_count_unit, is_active, archived, is_prep, track_stock, inventory_mode, retail_sell_price)
  values ('RL3 Crackers Original', 'Grocer', 'each', 1, true, false, false, true, 'scan', 8.50) returning id into a;
  insert into square_variation_identity (variation_id, item_id, item_name, variation_name, upc, price, is_archived)
  values ('RL3VAR-A', 'RL3ITEM-A', 'RL3 Crackers', 'Original', inner13, 8.5, false);
  insert into square_sales_map (square_variation_id, square_item_name, square_variation_name, retail_stock_item_id, retail_units_base, size, active)
  values ('RL3VAR-A', 'RL3 Crackers', 'Original', a, 1, 'regular', true);
  insert into supplier_prices (stock_item_id, supplier, pack_label, pack_grams, pack_cost, effective_from, is_preferred, needs_review)
  values (a, 'RL3 Test Supplier', 'carton', 8, 16, current_date - 60, true, false);
  insert into processed_invoices (source_id, supplier, invoice_number, invoice_date, department, line_count, booked_count, unmatched_count) values
    ('RL3-1', 'RL3 Test Supplier', 'RL3-INV-1', current_date - 2, 'Grocer', 2, 0, 2),
    ('RL3-2', 'RL3 Test Supplier', 'RL3-INV-2', current_date - 1, 'Grocer', 1, 0, 1);
  insert into ingest_unmatched (supplier, description, unit_price, invoice_date, qty, unit, source_tag, sku, department, seen_at) values
    ('RL3 Test Supplier', 'RL3 Crackers Original 250g (8)', 24, current_date - 2, 2, null, 'invoice:RL3-1', carton, 'Grocer', now()),
    ('RL3 Test Supplier', 'RL3 Crackers Original 250g (8)', 24, current_date - 1, 1, null, 'invoice:RL3-2', carton, 'Grocer', now()),
    ('RL3 Test Supplier', 'RL3 Unrelated Jam 250g (6)', 30, current_date - 2, 1, null, 'invoice:RL3-1', null, 'Grocer', now());
  insert into invoice_lines (source_id, line_no, supplier, booked, description, department, qty, invoice_date, invoice_number, kind)
  select substr(source_tag, 9), row_number() over (partition by source_tag order by id), 'RL3 Test Supplier', false, description, department, qty,
         invoice_date, 'RL3', 'invoice' from ingest_unmatched where supplier = 'RL3 Test Supplier';
end $$;
create view rl3_lines as
  select (select id from ingest_unmatched where source_tag = 'invoice:RL3-1' and description like 'RL3 Crackers%') l1,
         (select id from ingest_unmatched where source_tag = 'invoice:RL3-2' and description like 'RL3 Crackers%') l2,
         (select id from ingest_unmatched where description like 'RL3 Unrelated%') l3,
         (select id from stock_items where name = 'RL3 Crackers Original') item;

alter function public.delivery_retail_line_ok(bigint, text[]) rename to delivery_retail_line_ok_real;
create function public.delivery_retail_line_ok(p_unmatched_id bigint, p_produce text[] default null) returns boolean
language plpgsql as $$
begin
  perform pg_sleep(coalesce(nullif(current_setting('rl.delay', true), ''), '0')::numeric);
  return delivery_retail_line_ok_real(p_unmatched_id, p_produce);
end $$;
