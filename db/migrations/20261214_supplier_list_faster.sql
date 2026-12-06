-- supplier_list_faster — New delivery's supplier list loads in well under a second (was ~6 s). 6 Dec 2026.
-- STATUS: STAGED, NOT APPLIED. Apply only with Josh's yes. Independent of the page and Edge changes in the same PR.
-- Handover: docs/handover-2026-12-14-today-bundle-suppliers.md
--
-- Never places an order, emails a supplier, changes Square, stock, prices, invoices or the ledger. Read-only function.
--
-- Why: delivery_supplier_list (GET /suppliers) ran canonical_supplier for every invoice row against every supplier
-- (~100 x ~1,200), 5.7 s in the database (p50 6.6 s at the Edge). The rewrite makes each name canonical once.
-- Checked live 6 Dec in a read-only transaction: same rows and flags (md5) for Grocer; 5,698 ms -> 44 ms.
-- What it changes: delivery_supplier_list body only (same signature, STABLE SECURITY DEFINER, search_path, owner and
-- grants). No table or row changes.
-- Rollback: db/rollback/20261214_supplier_list_faster_rollback.sql (puts back the old body byte for byte).

do $guard$ begin
  if (select md5(prosrc) from pg_proc where oid = 'public.delivery_supplier_list(text)'::regprocedure) <> '0aa42d312c4303600909ee5a15d17a12' then
    raise exception 'supplier_list_faster refused: delivery_supplier_list is not the expected version';
  end if;
end $guard$;

CREATE OR REPLACE FUNCTION public.delivery_supplier_list(p_department text)
 RETURNS TABLE(name text, usual boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- 6 Dec 2026: each supplier name is made canonical once (canon, usual), not once per supplier per invoice row,
  -- which took ~5.7 s. Same list and the same "usual" flags.
  with raw as (
    select s.name as n from suppliers s
    union select coalesce(nullif(btrim(m.supplier), ''), m.contact_name) from xero_contact_map m where m.expense_type = 'stock'
    union select p.supplier from processed_invoices p
  ), canon as materialized (
    select distinct canonical_supplier(btrim(n)) as name from raw
     where n is not null and btrim(n) <> '' and btrim(n) !~* '^(statement|n/a|unknown|none|invoice)$'
  ), usual as materialized (
    select distinct canonical_supplier(x.s) as name from (
      select p.supplier as s from processed_invoices p where p.department = p_department
      union select coalesce(nullif(btrim(m.supplier), ''), m.contact_name) from xero_contact_map m
       where m.expense_type = 'stock' and m.department = p_department) x
  )
  select c.name, exists (select 1 from usual u where u.name = c.name) as usual
    from canon c
   order by c.name;
$function$;

do $check$ begin
  if (select md5(prosrc) from pg_proc where oid = 'public.delivery_supplier_list(text)'::regprocedure) <> 'a2eaffab53bc968ec80a5c3cfb25e7a6' then
    raise exception 'delivery_supplier_list body mismatch after apply';
  end if;
end $check$;
