-- Labels to print: the Square item name and shelf price on each row (port of PR #70 to the v46 base, 15 Dec 2026).
-- Each label item gains `square`: one entry per Square variation on that receipt's new-stock lines (skipped lines left
-- out, the same variation once). Every entry has a `state`, decided here so the page never shows a price it shouldn't:
--   ok          linked, in the synced catalogue, live, not archived, price above $0  -> item, variation, price, per
--   no_price    Square has no fixed price (variable pricing or not set)              -> item, variation; no price
--   archived    archived in Square                                                    -> item, variation; no price
--   inactive    no longer live in Square                                              -> item, variation; no price
--   not_found   the variation id is not in the synced catalogue                       -> nothing else
--   not_linked  the line has no Square variation yet                                  -> nothing else
-- `per` is 'per kg' or 'each' only when exactly one stock item maps to the variation and its count unit says so;
-- otherwise null and the page shows no unit (the same words the produce shelf tags use).
-- Unchanged: who may tick a label, Mark printed / Undo and the revision check (shift_label_set is not touched; the
-- guard below refuses to run if it differs from the reviewed body), and which receipts are listed (shift_handover).
-- Safe with the live Edge build (v46): its allowlist drops the new field until the v47 build ships.
-- Roll back: db/rollback/20261231_label_square_price_rollback.sql (restores the 20261220 body, md5-checked).

do $guard$ begin
  if to_regprocedure('public.shift_label_square(uuid)') is not null then
    raise exception 'label_square_price refused: already applied';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.shift_label_board()'))
     is distinct from '4f6282e6776a4e6c2e18d9f19da60aa1' then
    raise exception 'label_square_price refused: shift_label_board is not the 20261220 version this was written against';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.shift_label_set(uuid,boolean,integer)'))
     is distinct from '09e2eeb9e5f73c04d1084655a31e4d05' then
    raise exception 'label_square_price refused: shift_label_set (Mark printed / Undo) is not the reviewed version';
  end if;
  if (select count(*) from information_schema.columns c
       where c.table_schema = 'public' and (c.table_name, c.column_name, c.data_type) in (
         ('new_stock_lines','receipt_id','uuid'), ('new_stock_lines','square_variation_id','text'),
         ('new_stock_lines','status','text'), ('new_stock_lines','line_no','integer'),
         ('square_variation_identity','variation_id','text'), ('square_variation_identity','item_name','text'),
         ('square_variation_identity','variation_name','text'), ('square_variation_identity','price','numeric'),
         ('square_variation_identity','live','boolean'), ('square_variation_identity','is_archived','boolean'),
         ('square_sync_map','stock_item_id','bigint'), ('square_sync_map','square_variation_id','text'),
         ('stock_items','id','bigint'), ('stock_items','count_unit','text'))) <> 14 then
    raise exception 'label_square_price refused: a column this reads is missing or has another type';
  end if;
end $guard$;

insert into public.function_backup (label, fn_name, signature, definition)
select 'pre-label-square-price-2026-12-15', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p where p.oid = 'public.shift_label_board()'::regprocedure
   and not exists (select 1 from public.function_backup b where b.label = 'pre-label-square-price-2026-12-15' and b.fn_name = p.proname);

create function public.shift_label_square(p_receipt uuid)
returns jsonb language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  with lines as (
    select distinct on (coalesce(l.square_variation_id, 'line:' || l.line_no::text)) l.line_no, l.square_variation_id
      from public.new_stock_lines l
     where l.receipt_id = p_receipt and l.status is distinct from 'skipped'
     order by coalesce(l.square_variation_id, 'line:' || l.line_no::text), l.line_no
  ), shaped as (
    select ln.line_no, vi.item_name, nullif(nullif(btrim(vi.variation_name), ''), 'Regular') as variation, vi.price,
           case when ln.square_variation_id is null then 'not_linked'
                when vi.variation_id is null then 'not_found'
                when coalesce(vi.is_archived, false) then 'archived'
                when vi.live is not true then 'inactive'
                when vi.price is null or vi.price <= 0 then 'no_price'
                else 'ok' end as state,
           (select case when count(*) = 1 then max(case when s.count_unit = 'kg' then 'per kg'
                                                        when s.count_unit in ('each','ea') then 'each' end) end
              from public.square_sync_map m join public.stock_items s on s.id = m.stock_item_id
             where m.square_variation_id = ln.square_variation_id) as per
      from lines ln left join public.square_variation_identity vi on vi.variation_id = ln.square_variation_id
  )
  select coalesce(jsonb_agg(case
           when state in ('not_linked','not_found') then jsonb_build_object('state', state)
           when state = 'ok' then jsonb_build_object('state', state, 'item', item_name, 'variation', variation, 'price', price, 'per', per)
           else jsonb_build_object('state', state, 'item', item_name, 'variation', variation) end
         order by line_no) filter (where line_no is not null), '[]'::jsonb)
    from (select * from shaped order by line_no limit 50) x
$$;

create or replace function public.shift_label_board()
returns jsonb language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  with h as materialized (select public.shift_handover() as data),
  items as (
    select x.item || jsonb_build_object('revision',coalesce(c.revision,0),
                                        'square',public.shift_label_square((x.item->>'receipt_id')::uuid)) as item,
           coalesce(c.printed,false) as printed,x.pos
    from h cross join lateral jsonb_array_elements(h.data->'labels_ready') with ordinality x(item,pos)
    left join public.shift_label_checks c on c.receipt_id=(x.item->>'receipt_id')::uuid
  )
  select data || jsonb_build_object(
    'labels_ready',coalesce((select jsonb_agg(item order by pos) from items where not printed),'[]'::jsonb),
    'labels_printed',coalesce((select jsonb_agg(item order by pos) from items where printed),'[]'::jsonb))
  from h
$$;
revoke all on function public.shift_label_square(uuid), public.shift_label_board() from public, anon, authenticated;
grant execute on function public.shift_label_square(uuid), public.shift_label_board() to service_role;
