-- Live definitions read 23 Dec 2026, before 20270124_health_check_plan. Tables hold only the columns the view uses.
create table suppliers (name text, aliases text[]);
create table processed_invoices (id bigint primary key, source_id text, supplier text, invoice_date date, invoice_number text, line_count int, booked_count int, unmatched_count int, note text, department text);
create table xero_bills (bill_id uuid primary key, contact_id uuid, contact_name text, bill_number text, bill_date date, status text, amount_net numeric, amount_total numeric, has_attachments boolean);
create table xero_contact_map (contact_id uuid primary key, supplier text, expense_type text, department text);
create table xero_bill_ack (bill_id uuid primary key, reason text);
CREATE OR REPLACE FUNCTION public.canonical_supplier(p text)
 RETURNS text LANGUAGE sql STABLE COST 1000 SET search_path TO 'public' AS $function$
  with cleaned as (
    select nullif(btrim(regexp_replace(
             regexp_replace(coalesce(p, ''), '\s*\([^)]*\)\s*$', ''),
             '\s+', ' ', 'g')), '') as nm
  )
  select coalesce(
    (select s.name
       from suppliers s, cleaned c
      where lower(s.name) = lower(c.nm)
         or lower(c.nm) = any (coalesce(s.aliases, '{}'::text[]))
      order by length(s.name) desc
      limit 1),
    (select nm from cleaned),
    p);
$function$;
CREATE OR REPLACE FUNCTION public.norm_invoice_no(p text)
 RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO 'public', 'pg_temp' AS $function$
  select nullif(ltrim(regexp_replace(lower(coalesce(p,'')), '[^a-z0-9]', '', 'g'), '0'), '')
$function$;
create view v_xero_bill_match as
WITH pi AS (
         SELECT id, source_id, supplier, canonical_supplier(supplier) AS can, invoice_number, norm_invoice_no(invoice_number) AS nno,
            invoice_date, line_count, booked_count, unmatched_count, department
           FROM processed_invoices
          WHERE COALESCE(note, '') !~~ 'DUPLICATE%' AND COALESCE(note, '') !~~ 'STATEMENT%' AND COALESCE(note, '') !~~ 'SUPPORTING%'
        )
 SELECT x.bill_id, x.bill_date, x.contact_name, m.supplier, m.expense_type, m.department, x.bill_number, x.amount_net, x.amount_total,
    x.status, x.has_attachments,
    COALESCE(bynum.id, bydate.id) AS processed_invoice_id,
    COALESCE(bynum.source_id, bydate.source_id) AS source_id,
        CASE WHEN bynum.id IS NOT NULL THEN 'invoice_number' WHEN bydate.id IS NOT NULL THEN 'supplier_date' ELSE NULL END AS matched_on,
        CASE
            WHEN m.expense_type IS NULL THEN 'unclassified'
            WHEN m.expense_type = 'ignore' THEN 'ignored'
            WHEN m.expense_type = 'non_stock' THEN 'non_stock'
            WHEN COALESCE(bynum.id, bydate.id) IS NOT NULL THEN 'ingested'
            WHEN a.bill_id IS NOT NULL THEN 'acknowledged'
            WHEN x.bill_date < '2026-07-07'::date THEN 'pre_pipeline'
            WHEN x.bill_date >= (CURRENT_DATE - 3) THEN 'pending'
            ELSE 'not_ingested'
        END AS ingest_status,
    a.reason AS ack_reason
   FROM xero_bills x
     LEFT JOIN xero_contact_map m ON m.contact_id = x.contact_id
     LEFT JOIN xero_bill_ack a ON a.bill_id = x.bill_id
     LEFT JOIN LATERAL ( SELECT pi.id, pi.source_id FROM pi
          WHERE m.supplier IS NOT NULL AND pi.can = canonical_supplier(m.supplier) AND pi.nno IS NOT NULL AND pi.nno = norm_invoice_no(x.bill_number)
          ORDER BY pi.id LIMIT 1) bynum ON true
     LEFT JOIN LATERAL ( SELECT pi.id, pi.source_id FROM pi
          WHERE bynum.id IS NULL AND m.supplier IS NOT NULL AND pi.can = canonical_supplier(m.supplier) AND pi.invoice_date = x.bill_date AND (pi.nno IS NULL OR norm_invoice_no(x.bill_number) IS NULL)
          ORDER BY pi.id LIMIT 1) bydate ON true
  WHERE COALESCE(x.status, '') <> ALL (ARRAY['DELETED', 'VOIDED']);
