-- Match to a Square product that has no Supabase link yet (29 Nov 2026). Applied live as migration square_only_match_v2.
-- Problem: "Match existing product" searched Supabase stock_items only. About 900 live Square variations (e.g.
-- Alter Eco - Blackout / Total) have no stock item, so staff could not pick them.
-- Fix: delivery_retail_search_all also returns unlinked Square variations in the line's department (used only by the
-- updated page via ?square=1, so older pages are unaffected; nothing is dropped). Picking one calls delivery_square_adopt, which creates the stock
-- item and its Square links (same shape as existing retail links), then the normal match runs on that stock item.
-- Search matches every word in any order ("total blackout" finds "Alter Eco - Blackout / Total"), or a barcode.
-- Never changes Square. Never deletes. Idempotent: adopting a variation that is already linked returns its stock item.

-- Department a Square variation sells under, from its reporting category (or that category's root).
create or replace function square_variation_department(p_variation_id text)
returns text language sql stable set search_path to 'public' as $$
  select d.name
    from square_variation_identity v
    join square_categories c on c.square_category_id = v.reporting_category_id
    left join square_categories r on r.square_category_id = c.root_id
    join departments d on d.id = coalesce(c.department_id, r.department_id)
   where v.variation_id = p_variation_id
$$;

create or replace function delivery_square_adopt(p_unmatched_id bigint, p_variation_id text, p_by text default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare v record; u record; v_dept text; v_item bigint; v_name text; v_var text;
begin
  if coalesce(p_variation_id, '') !~ '^[A-Z0-9]{20,32}$' then
    return jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick the product.');
  end if;
  perform pg_advisory_xact_lock(hashtext('square_adopt:' || p_variation_id));
  select * into u from ingest_unmatched where id = p_unmatched_id;
  if not found then return jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'This line is not a waiting line.'); end if;
  select * into v from square_variation_identity where variation_id = p_variation_id;
  if not found or not v.live or v.is_archived then
    return jsonb_build_object('ok', false, 'code', 'not_eligible', 'error', 'That product is not live in Square.');
  end if;
  v_dept := square_variation_department(p_variation_id);
  if v_dept is distinct from canonical_department(u.department) or v_dept not in ('Grocer', 'Gift Store', 'Garden') then
    return jsonb_build_object('ok', false, 'code', 'not_eligible', 'error', 'That product is in a different department.');
  end if;
  -- already linked? return it (idempotent)
  select coalesce(sm.retail_stock_item_id, m.stock_item_id) into v_item
    from (select 1) x
    left join square_sales_map sm on sm.square_variation_id = p_variation_id and sm.active and sm.retail_stock_item_id is not null
    left join square_sync_map m on m.square_variation_id = p_variation_id
   limit 1;
  if v_item is not null then return jsonb_build_object('ok', true, 'stock_item_id', v_item, 'adopted', false); end if;

  v_var := nullif(btrim(coalesce(v.variation_name, '')), '');
  if v_var is not null and lower(v_var) = 'regular' then v_var := null; end if;
  v_name := v.item_name || coalesce(' - ' || v_var, '');
  insert into stock_items (name, department, count_unit, is_active, archived, track_stock, inventory_mode, product_group, variation_label,
                           retail_sell_price, grams_per_count_unit, yield_percentage)
  values (v_name, v_dept, 'each', true, false, true, 'scan', v.item_name, v_var, v.price, 1, 1.0)
  returning id into v_item;
  insert into square_sync_map (stock_item_id, square_variation_id, sync_price, sync_inventory, taxable, square_item_name, square_category_id, note)
  values (v_item, p_variation_id, false, true, true, v.item_name, v.reporting_category_id,
          left(format('Linked from Square via delivery app %s (line %s%s)', current_date, p_unmatched_id, coalesce(', ' || p_by, '')), 200));
  insert into square_sales_map (square_variation_id, square_item_name, square_variation_name, active, retail_stock_item_id, retail_units_base, price_source, note)
  values (p_variation_id, v.item_name, coalesce(v.variation_name, ''), true, v_item, 1, true, 'delivery app link ' || current_date);
  return jsonb_build_object('ok', true, 'stock_item_id', v_item, 'adopted', true, 'name', v_name);
end $$;

-- Option shape for an unlinked Square variation (no stock_item_id yet).
create or replace function delivery_square_option(p_unmatched_id bigint, p_variation_id text)
returns jsonb language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object(
    'stock_item_id', null, 'square_variation_id', v.variation_id, 'square_only', true,
    'name', v.item_name || case when coalesce(nullif(btrim(v.variation_name), ''), 'Regular') <> 'Regular' then ' – ' || v.variation_name else '' end,
    'count_unit', 'each', 'supplied_by_this_supplier', false, 'last_count', null, 'unit_cost_ex', null, 'shelf_price', v.price,
    -- the invoice may carry the item's own barcode or its carton (GTIN-14) code
    'barcode_match', coalesce(lpad(v.upc, 14, '0') in (lpad(nullif(regexp_replace(coalesce(u.sku, ''), '\D', '', 'g'), ''), 14, '0'),
                                                       lpad(delivery_gtin_inner(nullif(regexp_replace(coalesce(u.sku, ''), '\D', '', 'g'), '')), 14, '0')), false))
    from square_variation_identity v, ingest_unmatched u
   where v.variation_id = p_variation_id and u.id = p_unmatched_id
$$;

-- linked products, every word in any order (replaces the whole-phrase match; same signature, so the live page keeps working)
create or replace function delivery_retail_search(p_unmatched_id bigint, p_q text)
returns jsonb language sql stable security definer set search_path to 'public' as $$
  with q as (select replace(replace(btrim(coalesce(p_q, '')), '%', ''), '_', '') q)
  select case when not delivery_retail_line_ok(p_unmatched_id) then null else
    coalesce((select jsonb_agg(delivery_retail_option(p_unmatched_id, s.id) order by s.name)
                from (select s.id, s.name from stock_items s, ingest_unmatched u, q
                       where u.id = p_unmatched_id and length(q.q) >= 2
                         and s.department = canonical_department(u.department)
                         and not exists (select 1 from regexp_split_to_table(q.q, '\s+') w where w <> '' and s.name not ilike '%' || w || '%')
                         and delivery_retail_item_eligible(p_unmatched_id, s.id)
                       order by s.name limit 15) s), '[]') end
$$;

-- linked products first, then live Square products with no link yet (same department), by words or barcode
create or replace function delivery_retail_search_all(p_unmatched_id bigint, p_q text)
returns jsonb language sql stable security definer set search_path to 'public' as $$
  with q as (select replace(replace(btrim(coalesce(p_q, '')), '%', ''), '_', '') q),
  sq as (
    select v.variation_id, v.item_name || ' ' || coalesce(v.variation_name, '') nm
      from square_variation_identity v, ingest_unmatched u, q
     where u.id = p_unmatched_id and length(q.q) >= 2
       and v.live and not v.is_archived
       and (not exists (select 1 from regexp_split_to_table(q.q, '\s+') w
                         where w <> '' and (v.item_name || ' ' || coalesce(v.variation_name, '')) not ilike '%' || w || '%')
            or (q.q ~ '^\d{8,14}$' and lpad(v.upc, 14, '0') = lpad(q.q, 14, '0')))
       and not exists (select 1 from square_sales_map sm where sm.square_variation_id = v.variation_id and sm.active)
       and not exists (select 1 from square_sync_map m where m.square_variation_id = v.variation_id)
       and square_variation_department(v.variation_id) = canonical_department(u.department)
     order by 2 limit 15)
  select case when not delivery_retail_line_ok(p_unmatched_id) then null else
    coalesce(delivery_retail_search(p_unmatched_id, p_q), '[]'::jsonb)
    || coalesce((select jsonb_agg(delivery_square_option(p_unmatched_id, s.variation_id) order by s.nm) from sq s), '[]'::jsonb) end
$$;
-- same lock-down as the other delivery functions: only the Edge function's service role may call them
do $g$ declare f text; begin
  foreach f in array array['square_variation_department(text)', 'delivery_square_adopt(bigint, text, text)',
                           'delivery_square_option(bigint, text)', 'delivery_retail_search(bigint, text)', 'delivery_retail_search_all(bigint, text)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $g$;
