-- 6 Dec 2026 (Josh): a note and an "Also sold as halves" tick for new products coming in.
--   * Count job "None of these — it's a new product" gets an optional set-up note and the tick (page + Edge send
--     p_setup_note / p_also_half; older calls without them behave exactly as before).
--   * Photo-delivery new lines already had a note; they get the tick too (Edge keeps `also_half` on the line).
--   * Set-up: a line with also_half is named "<X> Whole" (like Cabbage Whole) and, once the whole is created and
--     linked, a matching "<X> Half" is created in Square at exactly half the whole price (variable if the whole is
--     variable), SKU "<whole sku>-H", mapped to the same stock item at 0.5 per sale (like Cabbage Half).
--     If "<X> Half" already exists in Square the variation is added to it. A failed half never undoes the whole;
--     it is noted on the line.
-- Rollback: select fn_backup_restore(f, 'pre-setup-note-half-2026-12-06') for f in
--   new_stock_apply, new_stock_wire, delivery_count_new_stock, delivery_count_answer (then drop the 7-arg
--   delivery_count_answer and new_stock_make_half).

-- 0. backups
insert into public.function_backup (label, fn_name, signature, definition)
select 'pre-setup-note-half-2026-12-06', p.proname, p.oid::regprocedure::text, pg_get_functiondef(p.oid)
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace and p.prokind = 'f'
   and p.proname in ('new_stock_apply', 'new_stock_wire', 'delivery_count_new_stock', 'delivery_count_answer');

-- 1. the Half maker
create or replace function public.new_stock_make_half(p_line_id bigint)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions', 'pg_temp' as $$
declare
  GST_TAX_ID constant text := 'AUSSALESTAXMLVAMYD4QJTY7';
  l public.new_stock_lines; r public.delivery_receipts; x jsonb; v_loc text := 'L1FP1XF6XW7Y4';
  v_name text; v_var text; v_price numeric; v_cost numeric; v_sku text; v_taxable boolean; v_item text; v_var_id text;
  v_obj jsonb; v_resp jsonb; v_key text; v_vendor text; v_note text;
begin
  select * into l from new_stock_lines where id = p_line_id for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'no such line'); end if;
  if l.status <> 'created' or l.square_variation_id is null or l.stock_item_id is null then
    return jsonb_build_object('ok', false, 'error', 'whole not created and linked yet');
  end if;
  if not coalesce((l.input->>'also_half')::boolean, false) then return jsonb_build_object('ok', false, 'error', 'not marked also sold as halves'); end if;
  if l.result ? 'half' and (l.result->'half'->>'square_variation_id') is not null then
    return jsonb_build_object('ok', true, 'already', true, 'half', l.result->'half');
  end if;
  select * into r from delivery_receipts where id = l.receipt_id;
  x := l.result;
  v_name := regexp_replace(btrim(x->>'item_name'), '\s+whole$', '', 'i') || ' Half';
  v_var := coalesce(nullif(btrim(x->>'variation_name'), ''), 'Regular');
  v_price := case when (x->>'price') is not null then round((x->>'price')::numeric / 2, 2) end;
  v_cost := case when (x->>'unit_cost_ex') is not null then round((x->>'unit_cost_ex')::numeric / 2, 4) end;
  v_taxable := coalesce((x->>'taxable')::boolean, true);
  v_sku := case when nullif(l.sku, '') is not null then l.sku || '-H' end;
  if v_sku is not null and exists (select 1 from square_variation_identity where sku = v_sku and is_archived is not true) then v_sku := null; end if;
  v_key := 'poppies-newstock-half-' || l.id;

  select item_id into v_item from square_variation_identity
   where lower(item_name) = lower(v_name) and is_archived is not true limit 1;
  if v_item is not null and exists (select 1 from square_variation_identity
       where item_id = v_item and lower(variation_name) = lower(v_var) and is_archived is not true) then
    select variation_id into v_var_id from square_variation_identity
     where item_id = v_item and lower(variation_name) = lower(v_var) and is_archived is not true limit 1;
    v_note := 'Half already in Square; linked it.';
  else
    -- halves don't track Square stock (like Cabbage Half): the inventory push only covers the whole, so a tracked half sits "sold out"
    v_obj := jsonb_build_object('item_id', coalesce(v_item, '#item'), 'name', v_var, 'track_inventory', false,
              'location_overrides', jsonb_build_array(jsonb_build_object('location_id', v_loc, 'track_inventory', false)), 'sellable', true, 'stockable', true,
              'pricing_type', case when v_price is null then 'VARIABLE_PRICING' else 'FIXED_PRICING' end);
    if v_price is not null then v_obj := v_obj || jsonb_build_object('price_money', jsonb_build_object('amount', round(v_price * 100)::int, 'currency', 'AUD')); end if;
    if v_sku is not null then v_obj := v_obj || jsonb_build_object('sku', v_sku); end if;
    if v_item is not null then
      v_resp := square_api('POST', '/v2/catalog/object', jsonb_build_object('idempotency_key', v_key,
        'object', jsonb_build_object('type', 'ITEM_VARIATION', 'id', '#var', 'present_at_all_locations', false,
          'present_at_location_ids', jsonb_build_array(v_loc), 'item_variation_data', v_obj)));
      v_var_id := v_resp->'body'->'catalog_object'->>'id';
    else
      v_resp := square_api('POST', '/v2/catalog/object', jsonb_build_object('idempotency_key', v_key,
        'object', jsonb_build_object('type', 'ITEM', 'id', '#item', 'present_at_all_locations', false,
          'present_at_location_ids', jsonb_build_array(v_loc),
          'item_data', jsonb_build_object('name', v_name, 'product_type', 'REGULAR', 'is_taxable', v_taxable,
            'tax_ids', case when v_taxable then jsonb_build_array(GST_TAX_ID) else '[]'::jsonb end,
            'categories', jsonb_build_array(jsonb_build_object('id', x->>'category_id', 'ordinal', 0)),
            'reporting_category', jsonb_build_object('id', x->>'category_id'),
            'variations', jsonb_build_array(jsonb_build_object('type', 'ITEM_VARIATION', 'id', '#var',
               'present_at_all_locations', false, 'present_at_location_ids', jsonb_build_array(v_loc), 'item_variation_data', v_obj))))));
      v_item := v_resp->'body'->'catalog_object'->>'id';
      v_var_id := v_resp->'body'->'catalog_object'->'item_data'->'variations'->0->>'id';
    end if;
    if (v_resp->>'status')::int <> 200 or v_var_id is null then
      update new_stock_lines set note = concat_ws('; ', note, 'Half not created: Square refused it'),
             result = result || jsonb_build_object('half', jsonb_build_object('error', left((v_resp->'body')::text, 300)))
       where id = l.id;
      return jsonb_build_object('ok', false, 'error', 'square refused', 'square', v_resp);
    end if;
    -- vendor and half cost, same vendor as the whole
    select e->>'vendor_id' into v_vendor
      from square_variation_identity v, jsonb_array_elements(coalesce(v.vendor_infos, '[]'::jsonb)) e
     where v.variation_id in (select y->>'variation_id' from jsonb_array_elements(new_stock_candidates(canonical_supplier(r.supplier), canonical_department(r.department))) y)
       and e->>'vendor_id' is not null
     group by 1 order by count(*) desc limit 1;
    if v_vendor is not null then
      perform square_api('POST', '/v2/catalog/batch-upsert', jsonb_build_object('idempotency_key', 'poppies-newstock-half-vendor-' || l.id,
        'batches', jsonb_build_array(jsonb_build_object('objects', jsonb_build_array(jsonb_build_object(
          'type', 'ITEM_VARIATION_VENDOR_INFO', 'id', '#vi', 'present_at_all_locations', false, 'present_at_location_ids', jsonb_build_array(v_loc),
          'item_variation_vendor_info_data', jsonb_build_object('vendor_id', v_vendor, 'item_variation_id', v_var_id, 'ordinal', 1)
            || case when v_cost is not null then jsonb_build_object('price_money', jsonb_build_object('amount', round(v_cost * 100)::int, 'currency', 'AUD')) else '{}'::jsonb end))))));
    end if;
  end if;

  -- a half sells half of the same stock item (like Cabbage Half: retail_units_base 0.5)
  insert into square_sales_map (square_variation_id, square_item_name, square_variation_name, retail_stock_item_id, retail_units_base, size, active, price_source, note)
  values (v_var_id, v_name, v_var, l.stock_item_id, 0.5, 'regular', true, true, 'new stock app half ' || current_date)
  on conflict (square_variation_id) do update set retail_stock_item_id = excluded.retail_stock_item_id, retail_units_base = 0.5, active = true;
  if v_price is not null then
    insert into square_price_snapshot (square_variation_id, square_item_id, variation_name, price_cents, captured_at)
    values (v_var_id, v_item, v_var, round(v_price * 100)::int, now())
    on conflict (square_variation_id) do update set price_cents = excluded.price_cents, captured_at = now();
  end if;
  update new_stock_lines set result = result || jsonb_build_object('half', jsonb_build_object(
           'item_name', v_name, 'variation_name', v_var, 'square_item_id', v_item, 'square_variation_id', v_var_id,
           'price', v_price, 'sku', v_sku, 'note', v_note))
   where id = l.id;
  insert into engine_runs (steps_ok, steps_failed, notes)
  values (1, 0, left(format('NEW-STOCK-HALF line=%s %s / %s price=%s var=%s', l.id, v_name, v_var, coalesce(v_price::text, 'variable'), v_var_id), 500));
  return jsonb_build_object('ok', true, 'square_item_id', v_item, 'square_variation_id', v_var_id, 'price', v_price, 'item_name', v_name);
end $$;
revoke all on function public.new_stock_make_half(bigint) from public, anon, authenticated;
grant execute on function public.new_stock_make_half(bigint) to service_role;

-- 2-5. surgical edits of the live definitions (each must match exactly once, or the migration stops)
do $mig$
declare d text; n int;
begin
  -- 2. new_stock_apply: also_half -> name the item "<X> Whole"
  d := pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure);
  n := (length(d) - length(replace(d, $a$v_item_name := btrim(d->>'item_name');$a$, ''))) / length($a$v_item_name := btrim(d->>'item_name');$a$);
  if n <> 1 then raise exception 'new_stock_apply anchor found % times', n; end if;
  d := replace(d, $a$v_item_name := btrim(d->>'item_name');$a$, $a$v_item_name := btrim(d->>'item_name');
  -- 6 Dec 2026 (Josh): a product also sold as halves is named "<X> Whole", like Cabbage Whole / Cabbage Half
  if coalesce((i->>'also_half')::boolean, false) and v_action = 'new_item' and v_item_name !~* '\s(whole|half)$' then
    v_item_name := v_item_name || ' Whole';
  end if;$a$);
  execute d;

  -- 3. new_stock_wire: after linking the whole, make the half
  d := pg_get_functiondef('public.new_stock_wire(bigint)'::regprocedure);
  if position('v_maxid bigint;' in d) = 0 then raise exception 'new_stock_wire declare anchor missing'; end if;
  d := replace(d, 'v_maxid bigint;', 'v_maxid bigint; v_half jsonb;');
  if position($a$  return jsonb_build_object('ok', true, 'status', 'created', 'stock_item_id', v_si, 'replay', v_replay, 'notes', v_notes);$a$ in d) = 0 then
    raise exception 'new_stock_wire return anchor missing';
  end if;
  d := replace(d, $a$  return jsonb_build_object('ok', true, 'status', 'created', 'stock_item_id', v_si, 'replay', v_replay, 'notes', v_notes);$a$,
$a$  -- 6 Dec 2026 (Josh): staff said it is also sold as halves: add the matching Half (a failure is noted; the whole stays)
  if not coalesce((x->>'known')::boolean, false) and coalesce((i->>'also_half')::boolean, false) then
    begin
      v_half := new_stock_make_half(l.id);
    exception when others then
      v_half := jsonb_build_object('ok', false, 'error', sqlerrm);
      update new_stock_lines set note = concat_ws('; ', note, 'Half not created: ' || left(sqlerrm, 200)) where id = l.id;
    end;
  end if;
  return jsonb_build_object('ok', true, 'status', 'created', 'stock_item_id', v_si, 'replay', v_replay, 'notes', v_notes, 'half', v_half);$a$);
  execute d;

  -- 4. delivery_count_new_stock: carry the set-up note and the halves tick onto the line
  d := pg_get_functiondef('public.delivery_count_new_stock(bigint)'::regprocedure);
  if position($a$'staff_units_per_invoice_unit', v_count,$a$ in d) = 0 then raise exception 'delivery_count_new_stock anchor missing'; end if;
  d := replace(d, $a$'staff_units_per_invoice_unit', v_count,$a$,
    $a$'staff_units_per_invoice_unit', v_count,
            'also_half', case when coalesce((t.answer->>'also_half')::boolean, false) then true end,
            'staff_note', nullif(btrim(coalesce(t.answer->>'setup_note', '')), ''),$a$);
  execute d;

  -- 5. delivery_count_answer: two optional arguments, kept on a new-product answer
  d := pg_get_functiondef('public.delivery_count_answer(bigint,bigint,numeric,text,text)'::regprocedure);
  if position('p_note text DEFAULT NULL::text)' in d) = 0 then raise exception 'delivery_count_answer signature anchor missing'; end if;
  d := replace(d, 'p_note text DEFAULT NULL::text)', 'p_note text DEFAULT NULL::text, p_setup_note text DEFAULT NULL::text, p_also_half boolean DEFAULT false)');
  if position($a$answer = jsonb_build_object('count', p_count, 'new_product', true, 'note', left(p_note, 300))$a$ in d) = 0 then
    raise exception 'delivery_count_answer answer anchor missing';
  end if;
  d := replace(d, $a$answer = jsonb_build_object('count', p_count, 'new_product', true, 'note', left(p_note, 300))$a$,
    $a$answer = jsonb_build_object('count', p_count, 'new_product', true, 'note', left(p_note, 300),
                                       'setup_note', nullif(left(btrim(coalesce(p_setup_note, '')), 300), ''), 'also_half', coalesce(p_also_half, false))$a$);
  drop function public.delivery_count_answer(bigint, bigint, numeric, text, text);
  execute d;
end $mig$;
revoke all on function public.delivery_count_answer(bigint, bigint, numeric, text, text, text, boolean) from public, anon, authenticated;
grant execute on function public.delivery_count_answer(bigint, bigint, numeric, text, text, text, boolean) to service_role;

-- 6. (6 Dec 2026, same release) retail waiting-line "It's a new product" carries the halves tick too.
insert into public.function_backup (label, fn_name, signature, definition)
select 'pre-setup-note-half-2026-12-06', p.proname, p.oid::regprocedure::text, pg_get_functiondef(p.oid)
  from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'delivery_retail_answer';
do $mig$
declare d text;
begin
  d := pg_get_functiondef('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'::regprocedure);
  if (length(d) - length(replace(d, $a$'staff_units_per_invoice_unit', v_units,$a$, ''))) / length($a$'staff_units_per_invoice_unit', v_units,$a$) <> 1 then
    raise exception 'delivery_retail_answer anchor not unique';
  end if;
  d := replace(d, $a$'staff_units_per_invoice_unit', v_units,$a$,
    $a$'staff_units_per_invoice_unit', v_units,
                'also_half', case when coalesce(v_body->'also_half' = 'true'::jsonb, false) then true end,$a$);
  execute d;
end $mig$;

-- 7. (6 Dec 2026, found while testing) vendor lookup bug: the Square mirror stores vendor infos as full catalog objects,
--    so the vendor id is at item_variation_vendor_info_data.vendor_id, not at the top level. The old lookup always
--    came back empty ("no Square vendor found for this supplier"), so new items got no vendor or unit cost in Square.
insert into public.function_backup (label, fn_name, signature, definition)
select 'pre-vendor-lookup-fix-2026-12-06', p.proname, p.oid::regprocedure::text, pg_get_functiondef(p.oid)
  from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('new_stock_wire', 'new_stock_make_half');
do $mig$
declare d text; f text;
begin
  foreach f in array array['public.new_stock_wire(bigint)', 'public.new_stock_make_half(bigint)'] loop
    d := pg_get_functiondef(f::regprocedure);
    if position($a$select e->>'vendor_id' into v_vendor$a$ in d) = 0 or position($a$and e->>'vendor_id' is not null$a$ in d) = 0 then
      raise exception 'vendor anchors missing in %', f;
    end if;
    d := replace(d, $a$select e->>'vendor_id' into v_vendor$a$,
                    $a$select coalesce(e->>'vendor_id', e->'item_variation_vendor_info_data'->>'vendor_id') into v_vendor$a$);
    d := replace(d, $a$and e->>'vendor_id' is not null$a$,
                    $a$and coalesce(e->>'vendor_id', e->'item_variation_vendor_info_data'->>'vendor_id') is not null$a$);
    execute d;
  end loop;
end $mig$;
