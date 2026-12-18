-- 19 Dec 2026 (Josh): a scanned barcode that belongs to an ARCHIVED Square product is no longer accepted as a new product.
-- What happened: Josh scanned the Top Dogs 10 Minute Game Set barcode on the Movie Fan Trivia Box line and on the Top Dogs
-- line. Top Dogs was already in Square (archived since Oct), and the barcode_known check skips archived products, so both
-- went to set-up as new products. This adds a second check right after barcode_known: an archived match is refused with
-- its name, so staff see they scanned the wrong item or that the product only needs bringing back.
-- Exact text change on the live function (md5 guarded); nothing else in delivery_retail_answer changes.
-- Undo: db/rollback/20270115_barcode_archived_guard_rollback.sql
do $m$
declare
  f regprocedure := 'public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'::regprocedure;
  d text := pg_get_functiondef(f);
  anchor text := $a$        if v_hit is not null then
          return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'barcode_known',
            'error', format('That barcode is already "%s". Choose "It''s something we already sell".', v_hit), 'product', v_hit));
        end if;$a$;
  added text := $b$
        select vi.item_name || case when coalesce(nullif(btrim(vi.variation_name), ''), 'Regular') <> 'Regular' then ' – ' || vi.variation_name else '' end
          into v_hit from square_variation_identity vi
         where lpad(vi.upc, 14, '0') = lpad(v_barcode, 14, '0') and vi.is_archived limit 1;
        if v_hit is not null then  -- 19 Dec 2026: archived in Square (Top Dogs scanned on the wrong line)
          return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'barcode_archived',
            'error', format('That barcode belongs to "%s", which is archived in Square. Check you scanned the item on this line. If you did, send this line to Josh to bring it back.', v_hit), 'product', v_hit));
        end if;$b$;
begin
  if md5(d) <> 'fd892645f841f80253d24e10062b63df' then
    raise exception 'delivery_retail_answer has changed since 19 Dec. Review the live source first.';
  end if;
  if (length(d) - length(replace(d, anchor, ''))) / length(anchor) <> 1 then
    raise exception 'barcode_known block not found exactly once';
  end if;
  execute replace(d, anchor, anchor || added);
end $m$;
