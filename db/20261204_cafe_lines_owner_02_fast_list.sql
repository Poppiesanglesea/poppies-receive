-- 4 Dec 2026: the list took ~3.5 s (v_unmatched_suggestions computes trigram suggestions for every open line).
-- The list now carries no suggestions; delivery_cafe_suggest(ids) works them out for one invoice's lines when opened.
-- Rollback: re-run 20261204_cafe_lines_owner_01.sql's delivery_cafe_lines_list and drop delivery_cafe_suggest.
create or replace function public.delivery_cafe_suggest(p_ids bigint[]) returns jsonb
language sql stable security definer set search_path to 'public', 'extensions' as $$
  select coalesce(jsonb_object_agg(z.id, z.items), '{}'::jsonb) from (
    select u.id, coalesce((select jsonb_agg(delivery_cafe_item_json(c.id, u.supplier) || jsonb_build_object('score', round(c.sc::numeric, 3)) order by c.mine desc, c.sc desc)
                    from (select si.id, similarity(lower(regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '')), lower(si.name)) sc,
                                 exists (select 1 from supplier_product_map m where m.stock_item_id = si.id and canonical_supplier(m.supplier) = canonical_supplier(u.supplier)) mine
                            from stock_items si
                           where not coalesce(si.archived, false) and coalesce(si.is_active, true) and coalesce(si.department, 'Cafe') = 'Cafe'
                             and similarity(lower(regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '')), lower(si.name)) > 0.15
                           order by 3 desc, 2 desc limit 4) c), '[]'::jsonb) items
      from ingest_unmatched u where u.id = any(p_ids[1:40]) and delivery_cafe_line_ok(u.id)) z;
$$;

create or replace function public.delivery_cafe_lines_list() returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v_cards jsonb;
begin
  with open_lines as (
         select o.id, o.supplier, o.description, o.qty, o.unit, o.unit_price, o.invoice_date, o.source_tag, o.department
           from v_ingest_unmatched_open o
          where coalesce(canonical_department(o.department), 'Cafe') = 'Cafe'),
       done_lines as (
         select u.id, u.supplier, u.description, u.qty, u.unit, u.unit_price, u.invoice_date, u.source_tag, u.department,
                a.action, a.result
           from (select distinct on (unmatched_id) * from delivery_cafe_answers
                  where created_at > now() - interval '48 hours' order by unmatched_id, created_at desc) a
           join ingest_unmatched u on u.id = a.unmatched_id
          where a.result->>'ok' = 'true'),
       lines as (
         select l.id, l.supplier, l.invoice_date, l.source_tag, jsonb_build_object(
                  'id', l.id, 'status', 'open', 'description', l.description, 'qty', l.qty, 'unit', l.unit,
                  'unit_price', l.unit_price, 'department', canonical_department(l.department)) j
           from open_lines l
         union all
         select d.id, d.supplier, d.invoice_date, d.source_tag, jsonb_build_object(
                  'id', d.id, 'status', case d.action when 'map' then 'mapped' else 'not_stock' end,
                  'description', d.description, 'qty', d.qty, 'unit', d.unit, 'unit_price', d.unit_price,
                  'done', d.result)
           from done_lines d)
  select jsonb_agg(c order by c->>'invoice_date' desc, c->>'supplier') into v_cards from (
    select jsonb_build_object(
             'source_id', coalesce(p.source_id, l.source_tag),
             'supplier', canonical_supplier(coalesce(p.supplier, min(l.supplier))),
             'invoice_number', p.invoice_number,
             'invoice_date', coalesce(p.invoice_date, max(l.invoice_date)),
             'open', count(*) filter (where l.j->>'status' = 'open'),
             'lines', jsonb_agg(l.j order by l.id)) c
      from lines l
      left join processed_invoices p on 'invoice:' || p.source_id = l.source_tag
     group by p.source_id, p.supplier, p.invoice_number, p.invoice_date, l.source_tag,
              case when p.source_id is null then canonical_supplier(l.supplier) end) z;
  return jsonb_build_object('cards', coalesce(v_cards, '[]'::jsonb));
end $$;

revoke all on function public.delivery_cafe_suggest(bigint[]) from public, anon, authenticated;
grant execute on function public.delivery_cafe_suggest(bigint[]) to service_role;
