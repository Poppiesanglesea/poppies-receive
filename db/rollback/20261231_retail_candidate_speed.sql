-- Only change the read path. Keep the signature, owner and existing grants.
do $guard$ begin
  if (select md5(prosrc) from pg_proc where oid='public.delivery_retail_candidates_bulk(bigint[])'::regprocedure)
     is distinct from 'e350e81963c6142c3e781fd923b623e9' then raise exception 'Candidate function changed. Recheck before applying.'; end if;
end $guard$;
create or replace function public.delivery_retail_candidates_bulk(p_ids bigint[])
returns table(unmatched_id bigint,candidates jsonb)
language sql stable security definer set search_path=public as $body$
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
$body$;
