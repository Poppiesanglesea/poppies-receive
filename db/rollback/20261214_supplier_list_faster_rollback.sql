-- Rollback for 20261214_supplier_list_faster: the 6 Dec 2026 body of delivery_supplier_list, byte for byte. Same output.
CREATE OR REPLACE FUNCTION public.delivery_supplier_list(p_department text)
 RETURNS TABLE(name text, usual boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with raw as (
    select s.name as n from suppliers s
    union select coalesce(nullif(btrim(m.supplier), ''), m.contact_name) from xero_contact_map m where m.expense_type = 'stock'
    union select p.supplier from processed_invoices p
  ), canon as (
    select distinct canonical_supplier(btrim(n)) as name from raw
     where n is not null and btrim(n) <> '' and btrim(n) !~* '^(statement|n/a|unknown|none|invoice)$'
  )
  select c.name,
         exists (select 1 from processed_invoices p where canonical_supplier(p.supplier) = c.name and p.department = p_department
                 union all
                 select 1 from xero_contact_map m where m.expense_type = 'stock' and m.department = p_department
                   and canonical_supplier(coalesce(nullif(btrim(m.supplier), ''), m.contact_name)) = c.name) as usual
    from canon c
   order by c.name;
$function$;

do $check$ begin
  if (select md5(prosrc) from pg_proc where oid = 'public.delivery_supplier_list(text)'::regprocedure) <> '0aa42d312c4303600909ee5a15d17a12' then
    raise exception 'delivery_supplier_list body mismatch after apply';
  end if;
end $check$;
