-- Rollback for 20261211_retail_lines_faster: puts back the 5 Dec 2026 body of delivery_retail_lines_list byte for byte.
-- Same output either way; only speed differs. Apply only with Josh's yes.
CREATE OR REPLACE FUNCTION public.delivery_retail_lines_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_mode text := coalesce((select value from app_config where key = 'new_stock_mode'), 'dry_run');
  v_produce text[] := delivery_retail_produce_suppliers(); v_cards jsonb;
begin
  with ids as (
         select u.id from ingest_unmatched u
           join processed_invoices p on 'invoice:' || p.source_id = u.source_tag
           left join delivery_retail_answers a on a.unmatched_id = u.id
          where p.invoice_date >= current_date - 30
            and (u.resolved_at is null or u.resolved_at > now() - interval '48 hours' or a.created_at > now() - interval '48 hours')
            and delivery_retail_line_ok(u.id, v_produce)),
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
             'lines', jsonb_agg(r.l order by u.id)) c
      from full_lines r
      join ingest_unmatched u on u.id = r.id
      join processed_invoices p on 'invoice:' || p.source_id = u.source_tag
     group by p.source_id, p.supplier, p.invoice_number, p.invoice_date) z;
  return jsonb_build_object('new_stock_mode', v_mode, 'cards', coalesce(v_cards, '[]'::jsonb));
end $function$;

do $check$ begin
  if (select md5(prosrc) from pg_proc where oid = 'public.delivery_retail_lines_list()'::regprocedure) <> '620bd5d6e80b3e07145be6009a2db687' then
    raise exception 'delivery_retail_lines_list body mismatch after apply';
  end if;
end $check$;
