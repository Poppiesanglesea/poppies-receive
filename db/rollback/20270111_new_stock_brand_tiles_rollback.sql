-- Undo 20270111_new_stock_brand_tiles.sql (live as migration new_stock_brand_tiles_and_guards, 17 Dec 2026).
-- Puts new_stock_candidates and new_stock_apply back exactly as they were before it, by taking out only what it added.
-- Run 20270112's rollback first if 20270112 is live (they touch different parts of new_stock_apply, but undo in order).
-- Each step checks its text is still there, so a later change makes it stop instead of undoing the wrong thing.
do $undo$
declare d text; s int; e int;
  c1 text := '  ), brands as (';
  c2 text := '  ), allv as (
    select * from linked union all select * from produce_unlinked union all select * from brand_tiles
  )';
  k text := '  -- 17 Dec 2026 (Josh): recognised, but not linked to stock: never close it silently
  if v_action = ''known'' and nullif(d->>''existing_stock_item_id'', '''') is null then
    update new_stock_lines set status = ''needs_josh'', note = ''Already in Square but not linked to stock. '' || coalesce(d->>''reason'', '''') where id = l.id;
    return jsonb_build_object(''ok'', true, ''status'', ''needs_josh'', ''why'', ''known_unlinked'');
  end if;

';
  b1 text := '  -- 17 Dec 2026 (Josh): a barcode already on a live tile is that product
  if v_upc is not null then';
  b2 text := '  if v_dept = ''Grocer'' then
    v_sku := coalesce(v_upc,';
begin
  d := pg_get_functiondef('public.new_stock_candidates(text,text)'::regprocedure);
  s := strpos(d, c1); e := strpos(d, c2);
  if s = 0 or e < s then raise exception 'new_stock_candidates is not the 20270111 version'; end if;
  execute left(d, s - 1) || '  ), allv as (
    select * from linked union all select * from produce_unlinked
  )' || substr(d, e + length(c2));

  d := pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure);
  if strpos(d, k) = 0 then raise exception 'new_stock_apply: known_unlinked guard not found'; end if;
  d := replace(d, k, '');
  s := strpos(d, b1); e := strpos(d, b2);
  if s = 0 or e < s then raise exception 'new_stock_apply: barcode guard not found'; end if;
  execute left(d, s - 1) || substr(d, e);
end $undo$;
