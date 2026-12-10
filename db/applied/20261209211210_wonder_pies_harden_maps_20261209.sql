-- RECORD ONLY: applied directly to the live database as Supabase migration 20261209211210 (wonder_pies_harden_maps_20261209).
-- Copied verbatim from supabase_migrations.schema_migrations on 10 Dec 2026. Do not re-run.

-- Josh 9 Dec 2026: "Repair, test and harden" / "Go".
-- 1) Family Cauli, Leek & Cheese (OMI59502, 26 Oct) matched generic "Veg" (pack 9) and booked 18 to archived item 259.
-- 2) Every Wonder Pies line seen so far gets its own SKU-keyed map; bare word maps removed so unknown lines queue for review.
create table if not exists public._wonder_pies_harden_before_20261209 as
select 'map'::text k, row_to_json(m)::jsonb j from public.supplier_product_map m where m.id in (234,235,236,237,238,239,543,2127)
union all select 'ledger', row_to_json(l)::jsonb from public.stock_ledger l where l.id = 74434
union all select 'price', row_to_json(p)::jsonb from public.supplier_prices p where p.id = 2532
union all select 'invline', row_to_json(i)::jsonb from public.invoice_lines i where i.id = 1479;
alter table public._wonder_pies_harden_before_20261209 enable row level security;
comment on table public._wonder_pies_harden_before_20261209 is 'Rollback for wonder_pies_harden_maps_20261209 (generic maps, cauli rows). Drop after 9 Jan 2027.';

do $$
declare v_id bigint; v_sup bigint := (select supplier_id from public.supplier_product_map where id = 841);
begin
  insert into public.stock_items (name, category, count_unit, grams_per_count_unit, is_prep, is_active, archived, retail_sell_price,
    perishable_no_stock, product_group, variation_label, count_method, wastage_pct, is_negligible, daily_waste_units, yield_percentage,
    department, track_stock, auto_reorder, order_basis, wastage_source, inventory_mode)
  values ('Wonder Pie (Family 1kg) - Cauliflower, Leek & Cheese', 'Frozen', 'each', 1, false, true, false, 34.90,
    false, 'Wonder Pies - Family Pie 1kg', 'Cauliflower, Leek & Cheese', 'auto', 0, false, 0, 1,
    'Grocer', true, false, 'demand', 'unset', 'scan')
  returning id into v_id;

  insert into public.supplier_product_map (supplier, match_text, stock_item_id, pack_grams, pack_unit, notes, supplier_id, sku) values
   ('Wonder Pies','Cauli, Leek & Cheese Vegetarian Pie (Family Size 1kg)', v_id, 1,'each','9 Dec 2026 harden; SKU-keyed', v_sup,'FAMPIE_CLCVEG'),
   ('Wonder Pies','Beef & Red Wine Pie (Standard Size 240g) - Box of 9', 255, 9,'each','9 Dec 2026 harden; SKU-keyed (was generic "Beef")', v_sup,'STANPIE_BRW_BOX9'),
   ('Wonder Pies','Beef, Cheese & Pepper Pie (Standard Size 240g) - Box of 9', 255, 9,'each','9 Dec 2026 harden; SKU-keyed (was generic "Beef")', v_sup,'STANPIE_BCP_BOX9'),
   ('Wonder Pies','Chicken & Mushroom Pie (Standard Size 240g) - Box of 9', 256, 9,'each','9 Dec 2026 harden; SKU-keyed (was generic "Chicken")', v_sup,'STANPIE_CM_BOX9'),
   ('Wonder Pies','Chicken & Vegetable Pie (Standard Size 240g) - Box of 9', 256, 9,'each','9 Dec 2026 harden; SKU-keyed (was generic "Chicken")', v_sup,'STANPIE_CV_BOX9'),
   ('Wonder Pies','Chicken Parma Pie (Standard Size 240g) - Box of 9', 256, 9,'each','9 Dec 2026 harden; SKU-keyed (was generic "Chicken")', v_sup,'STANPIE_CHPA_BOX9');

  update public.supplier_product_map set sku = 'STANNF_APP_BOX9', match_text = 'Apple Pie Sweet (Standard Size 180g) - Box of 9',
         notes = coalesce(notes||'; ','') || '9 Dec 2026: SKU added' where id = 2127;

  delete from public.supplier_product_map where id in (234,235,236,237,238,239,543) and supplier = 'Wonder Pies' and sku is null;

  update public.stock_ledger set stock_item_id = v_id, qty_base = 2,
    note = 'received 2 pack x 1 base (Cauli, Leek & Cheese Vegetarian Pie (Family Size 1kg)) [moved 9 Dec 2026 from archived Wonder Pie - Veg, was 18]'
  where id = 74434 and stock_item_id = 259;
  update public.supplier_prices set stock_item_id = v_id, pack_grams = 1, needs_review = false, is_preferred = true where id = 2532 and stock_item_id = 259;
  update public.invoice_lines set stock_item_id = v_id where id = 1479;

  insert into public.square_sales_map (square_variation_id, square_item_name, square_variation_name, size, active, retail_stock_item_id, retail_units_base, price_source)
  values ('GBGHJSY6DHKJXOSQNECCJUWH','Wonder Pies - Family Pie 1kg','Cauliflower, Leek & Cheese','regular', true, v_id, 1, true);
  insert into public.square_sync_map (stock_item_id, square_variation_id, square_item_name, retail_category, taxable, sync_price, sync_inventory, note, square_category_id)
  values (v_id,'GBGHJSY6DHKJXOSQNECCJUWH','Wonder Pies - Family Pie 1kg','Frozen', true, false, true,'Wired 9 Dec 2026 (Josh); price hand-set in Square (34.90)','JPFPRBOMPDEMPK5NFJGOX6O3');

  insert into public.stock_ledger (stock_item_id, qty_base, movement_type, source, note, occurred_at, channel, department, department_source) values
   (v_id,-1,'sale','square:order:FSyYBXgnjqAupFZysVGn89uappOZY','retail sale x1 [booked 9 Dec 2026: button was unmapped]','2026-11-07T12:46:15.597+11:00','retail','Grocer','captured'),
   (v_id,-1,'sale','square:order:1Idq79jUQdcSPxVXr5oecn74T2XZY','retail sale x1 [booked 9 Dec 2026: button was unmapped]','2026-11-07T13:48:29.403+11:00','retail','Grocer','captured');
end $$;
