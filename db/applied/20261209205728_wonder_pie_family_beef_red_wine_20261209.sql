-- RECORD ONLY: applied directly to the live database as Supabase migration 20261209205728 (wonder_pie_family_beef_red_wine_20261209).
-- Copied verbatim from supabase_migrations.schema_migrations on 10 Dec 2026. Do not re-run.

-- Josh approved 9 Dec 2026. "Beef & Red Wine Pie (Family Size 1kg)" (OMI61259, 25 Nov) matched the generic Wonder Pies map "Beef" (pack 9)
-- and booked 9 standard Beef pies (ledger 92573). Create the family item, give it its own SKU-keyed map, move the delivery (1 pie),
-- the parked price row, wire the Square variation FYQABIO6T7FOGX6DTMVQM3ZO, and book its one unmapped sale (3 Dec).
create table if not exists public._wonder_pie_brw_before_20261209 as
select 'ledger'::text k, row_to_json(l)::jsonb j from public.stock_ledger l where l.id = 92573
union all select 'price', row_to_json(p)::jsonb from public.supplier_prices p where p.id = 3454
union all select 'invline', row_to_json(i)::jsonb from public.invoice_lines i where i.id = 4225;
alter table public._wonder_pie_brw_before_20261209 enable row level security;
comment on table public._wonder_pie_brw_before_20261209 is 'Rollback for wonder_pie_family_beef_red_wine_20261209. Drop after 9 Jan 2027.';

do $$
declare v_id bigint; v_sup bigint;
begin
  insert into public.stock_items (name, category, count_unit, grams_per_count_unit, is_prep, is_active, archived, retail_sell_price,
    perishable_no_stock, product_group, variation_label, count_method, wastage_pct, is_negligible, daily_waste_units, yield_percentage,
    department, track_stock, auto_reorder, order_basis, wastage_source, inventory_mode)
  values ('Wonder Pie (Family 1kg) - Beef & Red Wine', 'Frozen', 'each', 1, false, true, false, 34.90,
    false, 'Wonder Pies - Family Pie 1kg', 'Beef & Red Wine', 'auto', 0, false, 0, 1,
    'Grocer', true, false, 'demand', 'unset', 'scan')
  returning id into v_id;

  select supplier_id into v_sup from public.supplier_product_map where id = 841;
  insert into public.supplier_product_map (supplier, match_text, stock_item_id, pack_grams, pack_unit, notes, supplier_id, sku)
  values ('Wonder Pies', 'Beef & Red Wine Pie (Family Size 1kg)', v_id, 1, 'each',
          'Created 9 Dec 2026 (Josh); SKU-keyed. Previously caught by generic "Beef" map (pack 9).', v_sup, 'FAMPIE_BRW_VAC');

  update public.stock_ledger set stock_item_id = v_id, qty_base = 1,
    note = 'received 1 pack x 1 base (Beef & Red Wine Pie (Family Size 1kg) - Vac Packed) [moved 9 Dec 2026 from Wonder Pie - Beef, was 9]'
  where id = 92573 and stock_item_id = 255;

  update public.supplier_prices set stock_item_id = v_id, pack_grams = 1, needs_review = false, is_preferred = true
  where id = 3454 and stock_item_id = 255;

  update public.invoice_lines set stock_item_id = v_id where id = 4225;

  insert into public.square_sales_map (square_variation_id, square_item_name, square_variation_name, size, active, retail_stock_item_id, retail_units_base, price_source)
  values ('FYQABIO6T7FOGX6DTMVQM3ZO', 'Wonder Pies - Family Pie 1kg', 'Beef & Red Wine', 'regular', true, v_id, 1, true);

  insert into public.square_sync_map (stock_item_id, square_variation_id, square_item_name, retail_category, taxable, sync_price, sync_inventory, note, square_category_id)
  values (v_id, 'FYQABIO6T7FOGX6DTMVQM3ZO', 'Wonder Pies - Family Pie 1kg', 'Frozen', true, false, true,
          'Wired 9 Dec 2026 (Josh); price hand-set in Square (34.90)', 'JPFPRBOMPDEMPK5NFJGOX6O3');

  insert into public.stock_ledger (stock_item_id, qty_base, movement_type, source, note, occurred_at, channel, department, department_source)
  values (v_id, -1, 'sale', 'square:order:7jnpE4hLdfeo76etQYE4vkgxVocZY', 'retail sale x1 [booked 9 Dec 2026: button was unmapped]',
          '2026-12-03T13:40:59.277+11:00', 'retail', 'Grocer', 'captured');
end $$;
