-- Labels to print: the Square item name and shelf price on each row (port of PR #70 to the v46 base, 15 Dec 2026).
-- Each label item gains `printed_at` (when it was ticked, null otherwise) and `square`: one entry per Square variation on that receipt's new-stock lines (skipped lines left
-- out, the same variation once). Every entry has a `state`, decided here so the page never shows a price it shouldn't:
--   ok          linked, in the synced catalogue, live, not archived, price above $0  -> item, variation, price, per
--   no_price    Square has no fixed price (variable pricing or not set)              -> item, variation; no price
--   archived    archived in Square                                                    -> item, variation; no price
--   inactive    no longer live in Square                                              -> item, variation; no price
--   not_found   the variation id is not in the synced catalogue                       -> nothing else
--   stale       the synced copy is missing its sync time or is over 48 hours old     -> item, variation; no price
--   not_linked  no Square variation on the line or (exactly one) on its stock item     -> nothing else
-- `per` is 'per kg' or 'each' only when exactly one stock item maps to the variation and its count unit says so;
-- otherwise null and the page shows no unit (the same words the produce shelf tags use).
-- A receipt is resolved only when it has at least one entry and every entry is ok. shift_label_set now refuses to
-- mark an unresolved receipt printed ({"ok":false,"reason":"check_required"}); Undo (printed=false) and the revision
-- check are unchanged. The guard refuses to run unless both functions are the reviewed 20261220 bodies.
-- Unchanged: which receipts are listed (shift_handover).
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
         ('new_stock_lines','status','text'), ('new_stock_lines','line_no','integer'), ('new_stock_lines','stock_item_id','bigint'),
         ('square_variation_identity','variation_id','text'), ('square_variation_identity','item_name','text'),
         ('square_variation_identity','variation_name','text'), ('square_variation_identity','price','numeric'),
         ('square_variation_identity','live','boolean'), ('square_variation_identity','is_archived','boolean'),
         ('square_sync_map','stock_item_id','bigint'), ('square_sync_map','square_variation_id','text'),
         ('square_variation_identity','synced_at','timestamp with time zone'),
         ('stock_items','id','bigint'), ('stock_items','count_unit','text'))) <> 16 then
    raise exception 'label_square_price refused: a column this reads is missing or has another type';
  end if;
end $guard$;

insert into public.function_backup (label, fn_name, signature, definition)
select 'pre-label-square-price-2026-12-15', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p where p.oid in ('public.shift_label_board()'::regprocedure, 'public.shift_label_set(uuid,boolean,integer)'::regprocedure)
   and not exists (select 1 from public.function_backup b where b.label = 'pre-label-square-price-2026-12-15' and b.fn_name = p.proname);

create function public.shift_label_square(p_receipt uuid)
returns jsonb language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  with raw as (
    -- A line linked later through its stock item (e.g. mapped to an existing Square tile) has no variation id of its
    -- own: use the stock item's one Square link when there is exactly one.
    select l.line_no, coalesce(l.square_variation_id,
             (select min(m.square_variation_id) from public.square_sync_map m
               where m.stock_item_id = l.stock_item_id having count(*) = 1)) as square_variation_id
      from public.new_stock_lines l
     where l.receipt_id = p_receipt and l.status is distinct from 'skipped'
  ), lines as (
    select distinct on (coalesce(r.square_variation_id, 'line:' || r.line_no::text)) r.line_no, r.square_variation_id
      from raw r
     order by coalesce(r.square_variation_id, 'line:' || r.line_no::text), r.line_no
  ), shaped as (
    select ln.line_no, vi.item_name, nullif(nullif(btrim(vi.variation_name), ''), 'Regular') as variation, vi.price,
           case when ln.square_variation_id is null then 'not_linked'
                when vi.variation_id is null then 'not_found'
                when vi.synced_at is null or vi.synced_at < now() - interval '48 hours' then 'stale'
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
    -- At most 150 (the Edge limit too), problems first, so a problem late in a long receipt is never cut off
    -- (shift_label_set relies on this).
    from (select * from shaped order by state = 'ok', line_no limit 150) x
$$;

create or replace function public.shift_label_board()
returns jsonb language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  with h as materialized (select public.shift_handover() as data),
  items as (
    select x.item || jsonb_build_object('revision',coalesce(c.revision,0),
                                        'square',public.shift_label_square((x.item->>'receipt_id')::uuid),
                                        'printed_at',case when c.printed then c.changed_at end) as item,
           coalesce(c.printed,false) as printed,x.pos
    from h cross join lateral jsonb_array_elements(h.data->'labels_ready') with ordinality x(item,pos)
    left join public.shift_label_checks c on c.receipt_id=(x.item->>'receipt_id')::uuid
  )
  select data || jsonb_build_object(
    'labels_ready',coalesce((select jsonb_agg(item order by pos) from items where not printed),'[]'::jsonb),
    'labels_printed',coalesce((select jsonb_agg(item order by pos) from items where printed),'[]'::jsonb))
  from h
$$;
-- The 20261220 body plus one check: printing needs a resolved receipt (see header). Undo is never blocked.
create or replace function public.shift_label_set(p_receipt uuid,p_printed boolean,p_revision integer)
returns jsonb language plpgsql security definer set search_path = pg_catalog, pg_temp as $$
declare v integer; sq jsonb;
begin
  if p_receipt is null or p_printed is null or p_revision is null or p_revision < 0 then
    return jsonb_build_object('ok',false);
  end if;
  perform pg_advisory_xact_lock(hashtextextended('shift-label:'||p_receipt::text,0));
  if not exists (select 1 from jsonb_array_elements(public.shift_handover()->'labels_ready') x
                 where x->>'receipt_id'=p_receipt::text) then
    return jsonb_build_object('ok',false);
  end if;
  if p_printed then
    sq := public.shift_label_square(p_receipt);
    if jsonb_array_length(sq) = 0 or exists (select 1 from jsonb_array_elements(sq) e where e->>'state' is distinct from 'ok') then
      return jsonb_build_object('ok',false,'reason','check_required');
    end if;
  end if;
  select revision into v from public.shift_label_checks where receipt_id=p_receipt;
  if coalesce(v,0) <> p_revision or (v is null and not p_printed) then
    return jsonb_build_object('ok',false);
  end if;
  insert into public.shift_label_checks(receipt_id,printed,revision) values(p_receipt,p_printed,1)
  on conflict(receipt_id) do update set printed=p_printed,revision=shift_label_checks.revision+1,changed_at=now();
  return jsonb_build_object('ok',true);
end $$;
revoke all on function public.shift_label_square(uuid), public.shift_label_board(), public.shift_label_set(uuid,boolean,integer) from public, anon, authenticated;
grant execute on function public.shift_label_square(uuid), public.shift_label_board(), public.shift_label_set(uuid,boolean,integer) to service_role;
