-- Synthetic Forage invoice 88684 as it stood before Josh matched it (14 Dec 2026). Run after
-- retail_match_hints_base.sql and the migration. Raises on the first failed check.
insert into app_config values ('new_stock_mode', 'live');
insert into stock_items (id, name, department, retail_sell_price, product_group) values
  (815, 'Alter Eco - Blackout - Sea Salt', 'Grocer', 9.9, 'Alter Eco - Blackout'),
  (2534, 'Alter Eco - Blackout - Total', 'Grocer', 9.9, 'Alter Eco - Blackout'),
  (2910, 'Alter Eco - Blackout - Super', 'Grocer', 9.9, 'Alter Eco - Blackout'),
  (2911, 'Alter Eco - Blackout - Classic', 'Grocer', 9.9, 'Alter Eco - Blackout'),
  (3001, 'Alter Eco - Truffles - Dark', 'Grocer', 12, 'Alter Eco - Truffles'),
  (3002, 'Honey - Raw', 'Grocer', 14, 'Honey'),
  (814, 'Proper Core - Sea Salt', 'Grocer', 6, null);
insert into square_variation_identity values
  ('V815', 'Alter Eco - Blackout', 'Sea Salt', null, 9.9), ('V2534', 'Alter Eco - Blackout', 'Total', null, 9.9),
  ('V2910', 'Alter Eco - Blackout', 'Super', null, 9.9), ('V2911', 'Alter Eco - Blackout', 'Classic', null, 9.9),
  ('V3001', 'Alter Eco - Truffles', 'Dark', null, 12), ('V3002', 'Honey', 'Raw', null, 14), ('V814', 'Proper Core', 'Sea Salt', null, 6);
insert into square_sales_map (retail_stock_item_id, square_variation_id, active)
  select id, 'V' || id, true from stock_items;
insert into supplier_product_map (supplier, stock_item_id, pack_grams) values
  ('Forage Company', 815, 12), ('Forage Company', 2534, 12), ('Forage Company', 814, 12);
insert into processed_invoices values ('S1', 'Forage Company', '88684', current_date, null);
insert into invoice_lines (source_id, supplier, description, unit_price_ex_gst, booked, stock_item_id) values
  ('S1', 'Forage Company', 'Alter Eco Dark Blackout 80g', 65.64, false, null),
  ('S1', 'Forage Company', 'Alter Eco Dark Sea Salt 80g', 65.64, true, 815),
  ('S1', 'Forage Company', 'Alter Eco Super Blackout 90% 75g', 65.64, false, null),
  ('S1', 'Forage Company', 'Alter Eco Total Blackout 100% 75g', 65.64, true, 2534),
  ('S1', 'Forage Company', 'Proper Core Marlborough Sea Salt 12x150g (MSL)', 53.52, true, 814);
insert into ingest_unmatched (id, supplier, description, unit_price, qty, sku, department, source_tag) values
  (2454, 'Forage Company', 'Alter Eco Dark Blackout 80g', 65.64, 1, 'AE-BLA', 'Grocer', 'invoice:S1'),
  (2455, 'Forage Company', 'Alter Eco Super Blackout 90% 75g', 65.64, 1, 'AE-SUP', 'Grocer', 'invoice:S1');

create function pg_temp.check(ok boolean, what text) returns void language plpgsql as $$
begin if ok is not true then raise exception 'FAIL: %', what; end if; raise notice 'ok: %', what; end $$;

select pg_temp.check((select jsonb_path_query_array(delivery_retail_candidates(2455), '$[*].stock_item_id') = '[2910]'), 'Super line: Super, matched by name');
select pg_temp.check((select delivery_retail_candidates(2455)->0->>'match' = 'name'), 'Super line option says match=name');
select pg_temp.check((select jsonb_path_query_array(delivery_retail_candidates(2454), '$[*].stock_item_id') = '[2911]'),
                     'Dark Blackout line: Classic only (Super left to its own line, Sea Salt/Total already linked to Forage, Truffles other range)');
select pg_temp.check((select delivery_retail_candidates(2454)->0->>'match' = 'range'), 'Classic option says match=range');
select pg_temp.check((select (delivery_retail_sibling_pack(2454)->>'units')::int = 12), 'sibling pack 12 for Dark Blackout');
select pg_temp.check((select jsonb_array_length(delivery_retail_sibling_pack(2454)->'names') = 2), 'sibling pack names Sea Salt and Total');
select pg_temp.check((select (delivery_retail_sibling_pack(2455)->>'units')::int = 12), 'sibling pack 12 for Super');
select pg_temp.check((select (delivery_retail_line_json(2454)->'sibling_pack'->>'units')::int = 12), 'line json carries sibling_pack');
select pg_temp.check((select (delivery_retail_lines_list()->'cards'->0->>'invoice_lines')::int = 5), 'card says 5 invoice lines');
select pg_temp.check((select jsonb_path_query_array(delivery_retail_lines_list()->'cards'->0->'lines', '$[*].candidates[0].stock_item_id') = '[2911, 2910]'),
                     'list view gives the same candidates');
select pg_temp.check((select (delivery_retail_lines_list()->'cards'->0->'lines'->0->'sibling_pack'->>'units')::int = 12), 'list view carries sibling_pack');
-- Super line resolved: Super no longer held back for it, so the Dark Blackout line now offers both
update ingest_unmatched set resolved_at = now() where id = 2455;
select pg_temp.check((select jsonb_path_query_array(delivery_retail_candidates(2454), '$[*].stock_item_id') = '[2911, 2910]'), 'Super offered once its own line is done');
update ingest_unmatched set resolved_at = null where id = 2455;
-- One-word range never used
select pg_temp.check((select delivery_retail_range_name(3002) is null), 'one-word range ignored');
-- Packs disagree: no sibling pack
update supplier_product_map set pack_grams = 6 where stock_item_id = 2534;
select pg_temp.check((select delivery_retail_sibling_pack(2454) is null), 'no sibling pack when packs disagree');
update supplier_product_map set pack_grams = 12 where stock_item_id = 2534;
-- Different price: not a sibling
update invoice_lines set unit_price_ex_gst = 70 where stock_item_id in (815, 2534);
select pg_temp.check((select delivery_retail_sibling_pack(2454) is null), 'no sibling pack when price differs');
update invoice_lines set unit_price_ex_gst = 65.64 where stock_item_id in (815, 2534);
-- Sibling not booked yet: no pack
update invoice_lines set booked = false where stock_item_id = 2534;
select pg_temp.check((select (delivery_retail_sibling_pack(2454)->>'units')::int = 12), 'one booked sibling is enough');
update invoice_lines set booked = false, stock_item_id = null where stock_item_id = 815;
select pg_temp.check((select delivery_retail_sibling_pack(2454) is null), 'no booked sibling, no pack');
-- Word-for-word match still wins over range
update ingest_unmatched set description = 'Alter Eco Classic Blackout 80g' where id = 2454;
select pg_temp.check((select delivery_retail_candidates(2454)->0->>'match' = 'name'), 'name match when the words are there');
-- grants
select pg_temp.check((select not has_function_privilege('anon', 'public.delivery_retail_sibling_pack(bigint)', 'execute')), 'anon cannot run sibling pack');
select pg_temp.check((select has_function_privilege('service_role', 'public.delivery_retail_range_name(bigint)', 'execute')), 'service_role can run range name');
