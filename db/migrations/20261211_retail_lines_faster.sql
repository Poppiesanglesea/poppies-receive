-- retail_lines_faster — the staff "Retail deliveries to finish" list loads about 3x faster. 5 Dec 2026 (file dated 11 Dec).
-- STATUS: STAGED, NOT APPLIED. Apply only with Josh's yes. Page and Edge changes in the same PR work with or without it.
-- Handover: docs/handover-2026-12-11-speed-and-josh-tab.md
--
-- Never places an order, emails a supplier, changes Square, stock, prices, invoices or the ledger. Read-only function.
--
-- Why: delivery_retail_lines_list (GET /retail-lines, loaded on Today and Deliveries) took 1.3-1.9 s in the database
-- (p90 4.3 s at the Edge). The planner applied delivery_retail_line_ok to every ingest_unmatched row (1,767 on 5 Dec)
-- before the 30-day / 48-hour filter. Doing the cheap filter first (materialized CTE) gives the SAME output:
-- checked live 5 Dec in a read-only transaction, md5 of the cards identical (e6b782d3603cbb687217f6f0e2e40c9f),
-- 1,344 ms -> 467 ms.
-- What it changes: delivery_retail_lines_list body only (same signature, STABLE SECURITY DEFINER, search_path, owner
-- and grants; CREATE OR REPLACE keeps privileges). No table or row changes.
-- Rollback: db/rollback/20261211_retail_lines_faster_rollback.sql (puts back the old body byte for byte).

do $guard$ begin
  -- the body this replaces must be the live one checked on 5 Dec 2026
  if (select md5(prosrc) from pg_proc where oid = 'public.delivery_retail_lines_list()'::regprocedure) <> '620bd5d6e80b3e07145be6009a2db687' then
    raise exception 'retail_lines_faster refused: delivery_retail_lines_list is not the expected version';
  end if;
end $guard$;

CREATE OR REPLACE FUNCTION public.delivery_retail_lines_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_mode text := coalesce((select value from app_config where key = 'new_stock_mode'), 'dry_run');
  v_produce text[] := delivery_retail_produce_suppliers(); v_cards jsonb;
begin
  -- recent: the cheap date/resolved filter first, materialized so the planner cannot push the per-line check
  -- delivery_retail_line_ok down onto every ingest_unmatched row (it ran on all ~1,800 rows; now ~180).
  with recent as materialized (
         select u.id from ingest_unmatched u
           join processed_invoices p on 'invoice:' || p.source_id = u.source_tag
           left join delivery_retail_answers a on a.unmatched_id = u.id
          where p.invoice_date >= current_date - 30
            and (u.resolved_at is null or u.resolved_at > now() - interval '48 hours' or a.created_at > now() - interval '48 hours')),
       ids as materialized (select recent.id from recent where delivery_retail_line_ok(recent.id, v_produce)),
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
  if (select md5(prosrc) from pg_proc where oid = 'public.delivery_retail_lines_list()'::regprocedure) <> '90a5700ed4eaf6385005513657c9cb85' then
    raise exception 'delivery_retail_lines_list body mismatch after apply';
  end if;
end $check$;
