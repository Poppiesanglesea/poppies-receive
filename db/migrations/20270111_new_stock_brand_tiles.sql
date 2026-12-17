-- APPLIED 17 Dec 2026 as Supabase migration new_stock_brand_tiles_and_guards (Josh: yes). This file is the statement as applied
-- (checked against supabase_migrations.schema_migrations 20261217211951 on 17 Dec). Undo: db/rollback/20270111_new_stock_brand_tiles_rollback.sql
-- Set-up sees every live tile of the supplier's brands, linked or not, categorised or not. A barcode already on a live
-- tile, or a recognised product with no stock link, goes to Josh instead of making a duplicate or closing silently.
do $draft$
declare d text; a text;
begin
  d := pg_get_functiondef('public.new_stock_candidates(text,text)'::regprocedure);
  a := '  ), allv as (
    select * from linked union all select * from produce_unlinked
  )';
  if strpos(d,a)=0 then raise exception 'candidates changed'; end if;
  execute replace(d, a, '  ), brands as (
    select distinct lower(btrim(split_part(item_name, '' - '', 1))) as brand from linked where item_name like ''% - %''
    union select lower(canonical_supplier(p_supplier))
  ), brand_tiles as (
    -- 17 Dec 2026 (Josh): every live tile of the same brand, linked or not, categorised or not
    select v.item_id, v.item_name, v.variation_id, v.variation_name, v.sku, v.upc, v.price,
           (select si.id from stock_items si where si.archived is not true and si.id = coalesce(
              (select sm.retail_stock_item_id from square_sales_map sm where sm.square_variation_id = v.variation_id and sm.active limit 1),
              (select m.stock_item_id from square_sync_map m where m.square_variation_id = v.variation_id limit 1))) as stock_item_id,
           v.reporting_category_id
      from square_variation_identity v
     where v.item_name like ''% - %'' and lower(btrim(split_part(v.item_name, '' - '', 1))) in (select brand from brands)
       and v.live is not false and v.is_archived is not true
       and coalesce(square_variation_department(v.variation_id), canonical_department(p_department)) = canonical_department(p_department)
       and v.variation_id not in (select variation_id from linked) and v.variation_id not in (select variation_id from produce_unlinked)
  ), allv as (
    select * from linked union all select * from produce_unlinked union all select * from brand_tiles
  )');

  d := pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure);
  a := '  if v_action = ''known'' then
    v_known := nullif(d->>''existing_stock_item_id'', '''')::bigint;';
  if strpos(d,a)=0 then raise exception 'apply known changed'; end if;
  d := replace(d, a, '  -- 17 Dec 2026 (Josh): recognised, but not linked to stock: never close it silently
  if v_action = ''known'' and nullif(d->>''existing_stock_item_id'', '''') is null then
    update new_stock_lines set status = ''needs_josh'', note = ''Already in Square but not linked to stock. '' || coalesce(d->>''reason'', '''') where id = l.id;
    return jsonb_build_object(''ok'', true, ''status'', ''needs_josh'', ''why'', ''known_unlinked'');
  end if;

' || a);
  a := '  if v_dept = ''Grocer'' then
    v_sku := coalesce(v_upc,';
  if strpos(d,a)=0 then raise exception 'apply sku changed'; end if;
  d := replace(d, a, '  -- 17 Dec 2026 (Josh): a barcode already on a live tile is that product
  if v_upc is not null then
    select v.item_name || coalesce('' - '' || nullif(btrim(v.variation_name), ''''), '''') into v_dup from square_variation_identity v
     where ltrim(v.upc, ''0'') = ltrim(v_upc, ''0'') and v.live is not false and v.is_archived is not true limit 1;
    if v_dup is not null then
      update new_stock_lines set price = v_price, status = ''needs_josh'', note = ''Barcode '' || v_upc || '' is already in Square on "'' || v_dup || ''".'' where id = l.id;
      return jsonb_build_object(''ok'', true, ''status'', ''needs_josh'', ''why'', ''barcode_exists'');
    end if;
  end if;
' || a);
  execute d;
end $draft$;
