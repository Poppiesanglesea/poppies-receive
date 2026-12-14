-- Clearer "Retail deliveries to finish" (14 Dec 2026, Josh chose "All three").
-- Forage invoice 88684: "Alter Eco Dark Blackout 80g" got no suggestion because the shop name "Alter Eco - Blackout -
-- Classic" has a word ("Classic") the invoice doesn't, and nothing hinted that the carton holds 12, although Sea Salt and
-- Total from the same range, same supplier and same $65.64 price on the same invoice were both saved as 12.
--
-- 1. delivery_retail_candidates_bulk: when no product matches word for word, offer products from the same range (the
--    Square item, or stock_items.product_group) when every word of the range name is in the invoice line. Skips products
--    already linked to this supplier (they have their own line) and products that match another waiting line from the
--    same invoice word for word (that line will take them). Range options carry 'match': 'range'; word-for-word and
--    barcode options carry 'match': 'name' / 'barcode'.
-- 2. delivery_retail_sibling_pack(bigint), new: the pack size other lines on the same invoice had, when they are from
--    the same supplier, start with the same two words (the brand), have the same price, are booked to stock, and their
--    saved packs all agree. Null otherwise. delivery_retail_line_json gains 'sibling_pack' for open lines.
-- 3. delivery_retail_lines_list: each card gains 'invoice_lines' (lines on the invoice) for "2 of 9 lines need a match".
-- Changed functions are replaced only when the live body is the md5 this was written against; old bodies backed up
-- as 'pre-retail-match-hints-2026-12-14'. No Edge change: /retail-lines passes cards and lines through untouched.
do $guard$ begin
  if to_regprocedure('public.delivery_retail_sibling_pack(bigint)') is not null then
    raise exception 'retail_match_hints refused: already applied';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.delivery_retail_candidates_bulk(bigint[])'))
     is distinct from '760f53e16cc514dbda4f9300767f582f' then
    raise exception 'retail_match_hints refused: delivery_retail_candidates_bulk is not the version this was written against';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.delivery_retail_line_json(bigint,boolean)'))
     is distinct from '9d55f52ca4b5842547a65c5b63940c08' then
    raise exception 'retail_match_hints refused: delivery_retail_line_json is not the version this was written against';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.delivery_retail_lines_list()'))
     is distinct from '90a5700ed4eaf6385005513657c9cb85' then
    raise exception 'retail_match_hints refused: delivery_retail_lines_list is not the version this was written against';
  end if;
end $guard$;

insert into function_backup (label, fn_name, signature, definition)
select 'pre-retail-match-hints-2026-12-14', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p
 where p.oid in ('public.delivery_retail_candidates_bulk(bigint[])'::regprocedure,
                 'public.delivery_retail_line_json(bigint,boolean)'::regprocedure,
                 'public.delivery_retail_lines_list()'::regprocedure)
   and not exists (select 1 from function_backup b where b.label = 'pre-retail-match-hints-2026-12-14' and b.fn_name = p.proname);

-- The range a stock item belongs to: its Square item name when it is one variation of a Square item with a named
-- variation, otherwise its product_group. Null when neither, or when the name has fewer than two words of 3+ letters
-- (a one-word range such as "Honey" would match too much).
create or replace function public.delivery_retail_range_name(p_stock_item_id bigint) returns text
language sql stable security definer set search_path to 'public' as $$
  select r from (
    select coalesce((select vi.item_name from square_sales_map sm join square_variation_identity vi on vi.variation_id = sm.square_variation_id
                      where sm.retail_stock_item_id = s.id and sm.active
                        and coalesce(nullif(btrim(vi.variation_name), ''), 'Regular') <> 'Regular' order by sm.id limit 1),
                    nullif(btrim(s.product_group), '')) r
      from stock_items s where s.id = p_stock_item_id) z
   where (select count(*) from regexp_split_to_table(lower(coalesce(r, '')), '[^a-z]+') w where length(w) >= 3) >= 2
$$;

create or replace function public.delivery_retail_candidates_bulk(p_ids bigint[])
 returns table(unmatched_id bigint, candidates jsonb)
 language sql stable security definer set search_path to 'public'
as $function$
  with l as materialized (
    select u.id, u.supplier, u.source_tag, regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '') d, canonical_department(u.department) dept,
           delivery_gtin_inner(nullif(regexp_replace(coalesce(u.sku, ''), '\D', '', 'g'), '')) inner13
      from ingest_unmatched u where u.id = any (p_ids)),
  dw as materialized (select distinct l.id, w from l, regexp_split_to_table(lower(l.d), '[^a-z]+') w where length(w) >= 3),
  it as materialized (select distinct s.id, s.department, left(w, 4) w4 from stock_items s, regexp_split_to_table(lower(s.name), '[^a-z]+') w
                       where s.department in (select dept from l) and s.archived is not true and length(w) >= 3),
  bc as materialized (select l.id lid, sm.retail_stock_item_id sid from l
                        join square_variation_identity vi on lpad(vi.upc, 13, '0') = l.inner13
                        join square_sales_map sm on sm.square_variation_id = vi.variation_id and sm.active
                       where l.inner13 is not null),
  pool as materialized (
    select dw.id lid, it.id sid from dw join l on l.id = dw.id join it on it.w4 = left(dw.w, 4) and it.department = l.dept
    union
    select dw.id, it.id from dw join l on l.id = dw.id join it on length(dw.w) = 3 and left(it.w4, 3) = dw.w and it.department = l.dept
    union
    select lid, sid from bc),
  ok as materialized (
    select p.lid, p.sid, case when exists (select 1 from bc where bc.lid = p.lid and bc.sid = p.sid) then 'barcode' else 'name' end how
      from pool p join l on l.id = p.lid join stock_items s on s.id = p.sid
     where (delivery_name_close(l.d, s.name) or exists (select 1 from bc where bc.lid = p.lid and bc.sid = p.sid))
       and delivery_retail_item_eligible(p.lid, p.sid)),
  -- Range fallback, only for lines with nothing above.
  bare as materialized (select l.* from l where not exists (select 1 from ok where ok.lid = l.id)),
  rng as materialized (
    select distinct b.id lid, p.sid, 'range'::text how
      from bare b join pool p on p.lid = b.id
      join lateral (select delivery_retail_range_name(p.sid) r) rn on rn.r is not null
     where delivery_name_close(b.d, rn.r)
       and not exists (select 1 from supplier_product_map m where m.stock_item_id = p.sid and m.supplier = canonical_supplier(b.supplier))
       and not exists (select 1 from ingest_unmatched o
                        join stock_items s on s.id = p.sid
                       where o.source_tag = b.source_tag and o.id <> b.id and o.resolved_at is null
                         and delivery_name_close(regexp_replace(o.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', ''), s.name))
       and delivery_retail_item_eligible(b.id, p.sid)),
  allopt as (select * from ok union all select * from rng),
  opt as (select a.lid, delivery_retail_option(a.lid, a.sid) || jsonb_build_object('match', a.how) o from allopt a)
  select l.id, coalesce((select jsonb_agg(o order by (o->>'barcode_match')::boolean desc, (o->>'supplied_by_this_supplier')::boolean desc, o->>'name')
                           from (select o from opt where opt.lid = l.id
                                  order by (o->>'barcode_match')::boolean desc, (o->>'supplied_by_this_supplier')::boolean desc, o->>'name' limit 10) z), '[]'::jsonb)
    from l
$function$;

-- Pack from matching lines on the same invoice (see header, point 2). Returns
-- {units, names: [shop names], price} or null. A saved pack is the supplier_product_map count for this supplier
-- (pack_grams / grams_per_count_unit, as last_count is worked out), whole numbers 2 to 500 only.
create or replace function public.delivery_retail_sibling_pack(p_unmatched_id bigint) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with u as (
    select u.id, u.supplier, u.unit_price, substr(u.source_tag, 9) source_id,
           (select string_agg(w, ' ') from (select w from regexp_split_to_table(lower(u.description), '[^a-z0-9]+') with ordinality t(w, n)
                                             where w <> '' order by n limit 2) z) brand
      from ingest_unmatched u where u.id = p_unmatched_id and u.source_tag like 'invoice:%' and u.unit_price > 0),
  sib as (
    select il.stock_item_id, s.name,
           (select round(m.pack_grams / nullif(s.grams_per_count_unit, 0), 2) from supplier_product_map m
             where m.stock_item_id = s.id and m.supplier = canonical_supplier(u.supplier) and m.pack_grams is not null
             order by m.id desc limit 1) pack
      from u join invoice_lines il on il.source_id = u.source_id and il.stock_item_id is not null and il.booked
                                   and round(il.unit_price_ex_gst, 2) = round(u.unit_price, 2)
      join stock_items s on s.id = il.stock_item_id
     where (select string_agg(w, ' ') from (select w from regexp_split_to_table(lower(il.description), '[^a-z0-9]+') with ordinality t(w, n)
                                             where w <> '' order by n limit 2) z) = u.brand
       and length(u.brand) >= 5)
  select case when count(*) > 0 and count(*) = count(pack) and count(distinct pack) = 1
                   and min(pack) between 2 and 500 and min(pack) = trunc(min(pack))
              then jsonb_build_object('units', min(pack)::int, 'names', jsonb_agg(distinct name), 'price', (select round(unit_price, 2) from u)) end
    from sib
$$;

revoke all on function public.delivery_retail_range_name(bigint) from public, anon, authenticated;
revoke all on function public.delivery_retail_sibling_pack(bigint) from public, anon, authenticated;
revoke all on function public.delivery_retail_candidates_bulk(bigint[]) from public, anon, authenticated;
do $g$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.delivery_retail_range_name(bigint) to service_role;
    grant execute on function public.delivery_retail_sibling_pack(bigint) to service_role;
    grant execute on function public.delivery_retail_candidates_bulk(bigint[]) to service_role;
  end if;
end $g$;

do $do$
declare d text; old_txt text; new_txt text;
begin
  d := pg_get_functiondef('public.delivery_retail_line_json(bigint,boolean)'::regprocedure);
  old_txt := $o$    'catalogue_pack', case when v_status = 'open' then delivery_retail_catalogue_pack(u.id) end,$o$;
  new_txt := $n$    'catalogue_pack', case when v_status = 'open' then delivery_retail_catalogue_pack(u.id) end,
    'sibling_pack', case when v_status = 'open' then delivery_retail_sibling_pack(u.id) end,$n$;
  if (length(d) - length(replace(d, old_txt, ''))) / length(old_txt) <> 1 then
    raise exception 'retail_match_hints refused: delivery_retail_line_json text not found exactly once';
  end if;
  execute replace(d, old_txt, new_txt);

  d := pg_get_functiondef('public.delivery_retail_lines_list()'::regprocedure);
  old_txt := $o$             'open', count(*) filter (where r.l->>'status' = 'open'),$o$;
  new_txt := $n$             'open', count(*) filter (where r.l->>'status' = 'open'),
             'invoice_lines', (select count(*) from invoice_lines il where il.source_id = p.source_id),$n$;
  if (length(d) - length(replace(d, old_txt, ''))) / length(old_txt) <> 1 then
    raise exception 'retail_match_hints refused: delivery_retail_lines_list text not found exactly once';
  end if;
  execute replace(d, old_txt, new_txt);
end $do$;
