-- Retail waiting lines load faster (22 Dec 2026, Claude; Josh's yes). Same results, less work; functions only, no data.
-- 1. delivery_retail_candidates_bulk: lines and product words join on one department + prefix key. Before, every line was
--    paired with every product word in its department and then filtered.
-- 2. delivery_retail_lines_list: the delivery_retail_line_ok rules run once over all recent lines, not once per line.
-- Refuses to run unless both live functions are the versions it was written against.
-- Check first: db/tests/retail_match_speed_equivalence.sql. Rollback: db/rollback/20270121_retail_match_speed_rollback.sql.
do $guard$ begin
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.delivery_retail_candidates_bulk(bigint[])')) is distinct from 'e350e81963c6142c3e781fd923b623e9' then
    raise exception 'public.delivery_retail_candidates_bulk(bigint[]) is not the version this was written against; stop and compare';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.delivery_retail_lines_list()')) is distinct from '9cc8edfc3063aca925eea474116b2830' then
    raise exception 'public.delivery_retail_lines_list() is not the version this was written against; stop and compare';
  end if;
end $guard$;

CREATE OR REPLACE FUNCTION public.delivery_retail_candidates_bulk(p_ids bigint[])
 RETURNS TABLE(unmatched_id bigint, candidates jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with l as materialized (
    select u.id, u.supplier, u.source_tag, regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '') d, canonical_department(u.department) dept,
           delivery_gtin_inner(nullif(regexp_replace(coalesce(u.sku, ''), '\D', '', 'g'), '')) inner13
      from ingest_unmatched u where u.id = any (p_ids)),
  -- k = department + first four letters: one key, so the join below never pairs every line with every product word.
  dw as materialized (select distinct l.id, l.dept || '|' || left(w, 4) k from l, regexp_split_to_table(lower(l.d), '[^a-z]+') w where length(w) >= 3),
  it as materialized (select distinct s.id, s.department, left(w, 4) w4 from stock_items s, regexp_split_to_table(lower(s.name), '[^a-z]+') w
                       where s.department in (select dept from l) and s.archived is not true and length(w) >= 3),
  bc as materialized (select l.id lid, sm.retail_stock_item_id sid from l
                        join square_variation_identity vi on lpad(vi.upc, 13, '0') = l.inner13
                        join square_sales_map sm on sm.square_variation_id = vi.variation_id and sm.active
                       where l.inner13 is not null),
  keys as materialized (
    select id, department || '|' || w4 k from it
    union all select id, department || '|' || left(w4,3) from it where length(w4)>3),
  pool as materialized (
    select dw.id lid,k.id sid from dw join keys k on k.k=dw.k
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
$function$
;

CREATE OR REPLACE FUNCTION public.delivery_retail_lines_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_mode text := coalesce((select value from app_config where key = 'new_stock_mode'), 'dry_run');
  v_produce text[] := delivery_retail_produce_suppliers(); v_cards jsonb;
begin
  -- recent: the cheap date/resolved filter first, materialized. ids: the same rules as delivery_retail_line_ok (keep
  -- the two in step), checked for all lines together, with each supplier's name looked up once instead of once per line.
  with recent as materialized (
         select u.id, u.supplier, u.department, u.qty, u.description, p.source_id, p.note from ingest_unmatched u
           join processed_invoices p on 'invoice:' || p.source_id = u.source_tag
           left join delivery_retail_answers a on a.unmatched_id = u.id
          where p.invoice_date >= current_date - 30
            and (u.resolved_at is null or u.resolved_at > now() - interval '48 hours' or a.created_at > now() - interval '48 hours')),
       sup as materialized (select z.supplier, canonical_supplier(z.supplier) cs from (select distinct supplier from recent) z),
       ids as materialized (select r.id from recent r join sup on sup.supplier is not distinct from r.supplier
                             where canonical_department(r.department) in ('Grocer', 'Gift Store', 'Garden')
                               and r.qty > 0 and r.description !~ '\[UNRESOLVED UNIT:'
                               and not delivery_is_test(r.source_id)
                               and coalesce(r.note, '') not like 'DUPLICATE%'
                               and not exists (select 1 from delivery_tasks t where t.unmatched_id = r.id)
                               and not (sup.cs = any (v_produce))),
       lines as materialized (select ids.id, delivery_retail_line_json(ids.id, false) l from ids),
       cand as materialized (select * from delivery_retail_candidates_bulk(coalesce((select array_agg(id) from lines where l->>'status' = 'open'), '{}'))),
       full_lines as (select lines.id, case when cand.unmatched_id is null then lines.l else lines.l || jsonb_build_object('candidates', cand.candidates) end l
                        from lines left join cand on cand.unmatched_id = lines.id)
  select jsonb_agg(c order by c->>'invoice_date' desc, c->>'supplier', c->>'source_id') into v_cards from (
    select jsonb_build_object(
             'source_id', p.source_id, 'supplier', canonical_supplier(p.supplier), 'invoice_number', p.invoice_number,
             'invoice_date', p.invoice_date,
             'department', case when count(distinct canonical_department(u.department)) = 1 then canonical_department(min(u.department)) end,
             'departments', to_jsonb(array_agg(distinct canonical_department(u.department) order by canonical_department(u.department))),
             'open', count(*) filter (where r.l->>'status' = 'open'),
             'invoice_lines', (select count(*) from invoice_lines il where il.source_id = p.source_id),
             'lines', jsonb_agg(r.l order by u.id)) c
      from full_lines r
      join ingest_unmatched u on u.id = r.id
      join processed_invoices p on 'invoice:' || p.source_id = u.source_tag
     group by p.source_id, p.supplier, p.invoice_number, p.invoice_date) z;
  return jsonb_build_object('new_stock_mode', v_mode, 'cards', coalesce(v_cards, '[]'::jsonb));
end $function$
;

revoke all on function public.delivery_retail_candidates_bulk(bigint[]) from public, anon, authenticated;
grant execute on function public.delivery_retail_candidates_bulk(bigint[]) to service_role;
revoke all on function public.delivery_retail_lines_list() from public, anon, authenticated;
grant execute on function public.delivery_retail_lines_list() to service_role;
