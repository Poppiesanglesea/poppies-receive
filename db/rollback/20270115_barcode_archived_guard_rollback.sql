-- Undo 20270115_barcode_archived_guard: remove the archived-barcode check, restoring the exact earlier text
-- (md5 fd892645f841f80253d24e10062b63df).
do $m$
declare
  f regprocedure := 'public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'::regprocedure;
  d text := pg_get_functiondef(f);
  added text := $b$
        select vi.item_name || case when coalesce(nullif(btrim(vi.variation_name), ''), 'Regular') <> 'Regular' then ' – ' || vi.variation_name else '' end
          into v_hit from square_variation_identity vi
         where lpad(vi.upc, 14, '0') = lpad(v_barcode, 14, '0') and vi.is_archived limit 1;
        if v_hit is not null then  -- 19 Dec 2026: archived in Square (Top Dogs scanned on the wrong line)
          return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'barcode_archived',
            'error', format('That barcode belongs to "%s", which is archived in Square. Check you scanned the item on this line. If you did, send this line to Josh to bring it back.', v_hit), 'product', v_hit));
        end if;$b$;
begin
  if position(added in d) = 0 then raise exception 'archived-barcode check not found; nothing to undo'; end if;
  execute replace(d, added, '');
  if md5(pg_get_functiondef(f)) <> 'fd892645f841f80253d24e10062b63df' then
    raise exception 'rollback did not restore the 19 Dec text exactly';
  end if;
end $m$;
