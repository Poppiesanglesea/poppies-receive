-- Preflight only, before applying. Expect zero differences. No product data returned.
with prod as materialized (select delivery_retail_produce_suppliers() x),recent as materialized (
         select u.id from ingest_unmatched u
           join processed_invoices p on 'invoice:' || p.source_id = u.source_tag
           left join delivery_retail_answers a on a.unmatched_id = u.id
          where p.invoice_date >= current_date - 30
            and (u.resolved_at is null or u.resolved_at > now() - interval '48 hours' or a.created_at > now() - interval '48 hours')),
       ids as materialized (select recent.id from recent where delivery_retail_line_ok(recent.id, (select x from prod))),
       lines as materialized (select ids.id, delivery_retail_line_json(ids.id, false) l from ids),
       input as materialized (select array(select id from lines where l->>'status'='open') ids),
before_change as materialized (select * from delivery_retail_candidates_bulk((select ids from input))),
after_change(unmatched_id,candidates) as materialized (
  with l as materialized (
    select u.id, u.supplier, u.source_tag, regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '') d, canonical_department(u.department) dept,
           delivery_gtin_inner(nullif(regexp_replace(coalesce(u.sku, ''), '\D', '', 'g'), '')) inner13
      from ingest_unmatched u where u.id = any ((select ids from input)::bigint[])),
  dw as materialized (select distinct l.id, w from l, regexp_split_to_table(lower(l.d), '[^a-z]+') w where length(w) >= 3),
  it as materialized (select distinct s.id, s.department, left(w, 4) w4 from stock_items s, regexp_split_to_table(lower(s.name), '[^a-z]+') w
                       where s.department in (select dept from l) and s.archived is not true and length(w) >= 3),
  bc as materialized (select l.id lid, sm.retail_stock_item_id sid from l
                        join square_variation_identity vi on lpad(vi.upc, 13, '0') = l.inner13
                        join square_sales_map sm on sm.square_variation_id = vi.variation_id and sm.active
                       where l.inner13 is not null),
  keys as materialized (
    select id, department, w4 prefix from it
    union all select id, department, left(w4,3) from it where length(w4)>3),
  pool as materialized (
    select dw.id lid,k.id sid from dw join l on l.id=dw.id
      join keys k on k.prefix=left(dw.w,4) and k.department=l.dept
    union select lid,sid from bc),
  pairs as materialized (
    select p.lid,p.sid,l.d,s.name,exists(select 1 from bc where bc.lid=p.lid and bc.sid=p.sid) barcode
    from pool p join l on l.id=p.lid join stock_items s on s.id=p.sid),
  ok as materialized (
    select lid,sid,case when barcode then 'barcode' else 'name' end how
      from pairs where case when barcode or delivery_name_close(d,name) then delivery_retail_item_eligible(lid,sid) else false end),
  -- Range fallback, only for lines with nothing above.
  bare as materialized (select l.* from l where not exists (select 1 from ok where ok.lid = l.id)),
  range_pool as materialized (select b.id lid,b.d,b.supplier,b.source_tag,p.sid
    from bare b join pool p on p.lid=b.id),
  ranges as materialized (select k.sid,delivery_retail_range_name(k.sid) r from (select distinct sid from range_pool) k),
  range_hits as materialized (
    select b.* from range_pool b join ranges rn on rn.sid=b.sid where rn.r is not null and delivery_name_close(b.d,rn.r)),
  rng as materialized (
    select distinct b.lid,b.sid,'range'::text how
      from range_hits b
     where not exists (select 1 from supplier_product_map m where m.stock_item_id = b.sid and m.supplier = canonical_supplier(b.supplier))
       and not exists (select 1 from ingest_unmatched o
                        join stock_items s on s.id = b.sid
                       where o.source_tag = b.source_tag and o.id <> b.lid and o.resolved_at is null
                         and delivery_name_close(regexp_replace(o.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', ''), s.name))
       and delivery_retail_item_eligible(b.lid, b.sid)),
  allopt as (select * from ok union all select * from rng),
  opt as materialized (select a.lid, delivery_retail_option(a.lid, a.sid) || jsonb_build_object('match', a.how) o from allopt a)
  select l.id, coalesce((select jsonb_agg(o order by (o->>'barcode_match')::boolean desc, (o->>'supplied_by_this_supplier')::boolean desc, o->>'name')
                           from (select o from opt where opt.lid = l.id
                                  order by (o->>'barcode_match')::boolean desc, (o->>'supplied_by_this_supplier')::boolean desc, o->>'name' limit 10) z), '[]'::jsonb)
    from l
)
select count(*) lines_checked,count(*) filter(where b.candidates is distinct from a.candidates) differences
from before_change b full join after_change a using(unmatched_id);