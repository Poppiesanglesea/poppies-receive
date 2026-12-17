-- NOT APPLIED until Josh says yes. 17 Dec 2026 (Josh).
-- 1. new_stock_name_blank: when a new option joins a tile whose one other live option has no name, name that option
--    (the size Claude read from the document or Josh's note, else "Regular") in Square and Supabase. Name only: price,
--    codes, unit and vendor links are sent back exactly as read. A failure is noted; the new product stays.
-- 2. new_stock_apply: josh_match (set only by Josh's own confirm) lets "already in Square" through for a line staff
--    called new, and the pack is the staff count when there is one.
create or replace function public.new_stock_name_blank(p_line_id bigint)
 returns jsonb language plpgsql security definer set search_path to 'public', 'extensions', 'pg_temp'
as $f$
declare l new_stock_lines%rowtype; v_var text; v_n int; v_name text; g jsonb; obj jsonb; r jsonb; v_req jsonb;
begin
  select * into l from new_stock_lines where id = p_line_id;
  if not found or l.decision->>'action' is distinct from 'new_variation' or l.square_item_id is null or l.square_variation_id is null then
    return jsonb_build_object('ok', true, 'skipped', 'not a new option');
  end if;
  select count(*), min(variation_id) into v_n, v_var from square_variation_identity
   where item_id = l.square_item_id and variation_id <> l.square_variation_id and live is not false and is_archived is not true;
  if v_n <> 1 then return jsonb_build_object('ok', true, 'skipped', 'tile has ' || v_n || ' other options'); end if;
  v_name := left(coalesce(nullif(btrim(l.decision->>'blank_sibling_name'), ''), 'Regular'), 60);
  if lower(v_name) = lower(btrim(coalesce(l.result->>'variation_name', ''))) then
    return jsonb_build_object('ok', true, 'skipped', 'same name as the new option');
  end if;
  g := price_square_get(v_var);   -- Square itself, not the mirror
  if not coalesce((g->>'ok')::boolean, false) then return jsonb_build_object('ok', false, 'error', g->>'error'); end if;
  obj := g->'object';
  if btrim(coalesce(obj->'item_variation_data'->>'name', '')) <> '' then return jsonb_build_object('ok', true, 'skipped', 'already named'); end if;
  if obj->'item_variation_data'->>'item_id' is distinct from l.square_item_id then return jsonb_build_object('ok', false, 'error', 'different tile'); end if;
  obj := jsonb_set(obj, '{item_variation_data,name}', to_jsonb(v_name));
  v_req := jsonb_build_object('idempotency_key', 'poppies-newstock-blank-' || l.id, 'object', obj);
  if to_regprocedure('pg_temp.square_mock_post(jsonb)') is not null then
    execute 'select pg_temp.square_mock_post($1)' into r using v_req;
  else
    r := square_api('POST', '/v2/catalog/object', v_req);
  end if;
  if coalesce((r->>'status')::int, 0) <> 200 then return jsonb_build_object('ok', false, 'error', 'Square ' || coalesce(r->>'status', 'no response')); end if;
  update square_sales_map set square_variation_name = v_name where square_variation_id = v_var;
  update square_price_snapshot set variation_name = v_name where square_variation_id = v_var;
  update square_variation_identity set variation_name = v_name where variation_id = v_var;
  update stock_items s set variation_label = v_name
   where coalesce(nullif(btrim(s.variation_label), ''), 'Regular') = 'Regular'
     and s.id in (select retail_stock_item_id from square_sales_map where square_variation_id = v_var and active);
  return jsonb_build_object('ok', true, 'variation_id', v_var, 'named', v_name);
end $f$;
revoke all on function public.new_stock_name_blank(bigint) from public, anon, authenticated;
grant execute on function public.new_stock_name_blank(bigint) to service_role;

do $m$
declare d text; a text;
begin
  d := pg_get_functiondef('public.new_stock_wire(bigint)'::regprocedure);
  a := '  return jsonb_build_object(''ok'', true, ''status'', ''created'', ''stock_item_id'', v_si, ''replay'', v_replay, ''notes'', v_notes, ''half'', v_half);';
  if strpos(d, a) = 0 then raise exception 'new_stock_wire changed'; end if;
  execute replace(d, a, '  -- 17 Dec 2026 (Josh): name the tile''s blank original option (a failure is noted; the new product stays)
  if not coalesce((x->>''known'')::boolean, false) then
    declare v_blank jsonb;
    begin
      v_blank := new_stock_name_blank(l.id);
      update new_stock_lines set result = result || jsonb_build_object(''blank_original'', v_blank),
             note = case when (v_blank->>''ok'')::boolean then note else concat_ws(''; '', note, ''Original option not named: '' || left(v_blank->>''error'', 200)) end
       where id = l.id;
    exception when others then
      update new_stock_lines set note = concat_ws(''; '', note, ''Original option not named: '' || left(sqlerrm, 200)) where id = l.id;
    end;
  end if;
' || a);

  d := pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure);
  a := '  if v_action = ''known'' and i ? ''staff_units_per_invoice_unit'' then';
  if strpos(d, a) = 0 then raise exception 'new_stock_apply changed (known)'; end if;
  d := replace(d, a, '  if v_action = ''known'' and i ? ''staff_units_per_invoice_unit'' and not coalesce((i->>''josh_match'')::boolean, false) then');
  a := 'coalesce(nullif(d->>''units_per_invoice_unit'', '''')::numeric, 1)
                       * coalesce((select nullif(s.grams_per_count_unit, 0)';
  if strpos(d, a) = 0 then raise exception 'new_stock_apply changed (pack)'; end if;
  d := replace(d, a, 'coalesce(nullif(i->>''staff_units_per_invoice_unit'', '''')::numeric, nullif(d->>''units_per_invoice_unit'', '''')::numeric, 1)
                       * coalesce((select nullif(s.grams_per_count_unit, 0)');
  execute d;
end $m$;
