-- Undo 20270112_setup_reply.sql. Names already given in Square stay.
do $m$
declare d text; s int; e int; m1 text := '  -- 17 Dec 2026 (Josh): name the tile''s blank original option'; m2 text := '  return jsonb_build_object(''ok'', true, ''status'', ''created'', ''stock_item_id'', v_si';
begin
  d := pg_get_functiondef('public.new_stock_wire(bigint)'::regprocedure);
  s := strpos(d, m1); e := strpos(d, m2);
  if s = 0 or e < s then raise exception 'new_stock_wire is not the 20270112 version'; end if;
  execute left(d, s - 1) || substr(d, e);
  d := pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure);
  execute replace(replace(d, ' and not coalesce((i->>''josh_match'')::boolean, false) then', ' then'),
    'coalesce(nullif(i->>''staff_units_per_invoice_unit'', '''')::numeric, nullif(d->>''units_per_invoice_unit'', '''')::numeric, 1)
                       * coalesce((select', 'coalesce(nullif(d->>''units_per_invoice_unit'', '''')::numeric, 1)
                       * coalesce((select');
end $m$;
drop function if exists public.new_stock_name_blank(bigint);
