-- 20270124_health_check_plan (23 Dec 2026, Claude; Josh: work through the hardening list). APPLIED 23 Dec 2026, ~4:17 pm
-- Melbourne, on Josh's yes (live migration health_check_plan, same SQL). First full run: 24 Dec 6:12 am.
-- 20270122 moved the full health check to its own 6:12 am run. The first one, 23 Dec, still crashed the database 76 seconds
-- in (nightly_close, at 6:05, was safe). Two parts of v_pipeline_health_live do nearly all the work:
--   1. Check 5 (order sheet) carries the whole live v_supplier_order_sheet as a fallback: 881 plan nodes and 65 MB just to
--      plan, even when the 20-minute snapshot is fresh and the fallback never runs. Now it reads the snapshot only, and an old or
--      missing snapshot shows as 'warn' with its date.
--   2. Checks 17 and 18 both read v_xero_bill_match, which worked out canonical_supplier() and norm_invoice_no() again for
--      every bill x invoice pair (about 1,300 x 1,300). Now each is worked out once per row and matched by joins. Same columns,
--      same rules, same rows (db/tests/run_health_check_plan_local.sh compares old and new).
--   3. The 6:12 am job is cut off after 60 seconds instead of 3 minutes. Every part was timed alone on live: about 17 s in all.
-- Planning the whole check drops from ~109 MB to ~11 MB (measured on live, plan only). The complete new check has not been
-- run in one go on live; the first real run is the proof.
-- v_expense_allocation, v_invoice_totals_check and v_xero_ingest_gaps read the same view and get faster too.
-- PRs 61 and 103 add checks to v_pipeline_health_live: rebase them on this.
-- Rollback: db/rollback/20270124_health_check_plan_rollback.sql.
begin;
set local lock_timeout = '5s';

do $do$
declare d text; o text; n text; a int; b int;
begin
  d := pg_get_viewdef('public.v_pipeline_health_live'::regclass, true);
  if md5(d) <> 'f0f8380cb0a402e3a88fa478517dae42' then
    raise exception 'v_pipeline_health_live has changed since this migration was written; not applied';
  end if;
  a := strpos(d, 'sheet AS MATERIALIZED ('); b := strpos(d, 'weather AS MATERIALIZED (');
  d := left(d, a - 1) || $n$sheet AS MATERIALIZED (
         SELECT count(*) FILTER (WHERE o.order_hold_reason IS NOT NULL) AS held,
                count(*) FILTER (WHERE o.order_hold_reason LIKE 'negative%') AS need_count,
                (SELECT max(m.built_at) FROM order_sheet_snapshot_meta m) AS as_at
           FROM order_sheet_snapshot o
        ), $n$ || substr(d, b);
  o := $o$to_char((sheet.as_at AT TIME ZONE 'Australia/Melbourne'::text), 'HH24:MI'::text)$o$;
  n := $n$COALESCE(to_char(sheet.as_at AT TIME ZONE 'Australia/Melbourne', CASE WHEN sheet.as_at < now() - interval '1 hour' THEN 'DD Mon HH24:MI "(old)"' ELSE 'HH24:MI' END), 'never built')$n$;
  if strpos(d, o) = 0 then raise exception 'order sheet wording not found'; end if;
  d := replace(d, o, n);
  o := 'WHEN sheet.need_count > 20 THEN';
  if strpos(d, o) = 0 then raise exception 'order sheet status not found'; end if;
  d := replace(d, o, $n$WHEN sheet.need_count > 20 OR COALESCE(sheet.as_at, '-infinity') < now() - interval '1 hour' THEN$n$);
  if strpos(d, 'v_supplier_order_sheet') > 0 then raise exception 'live order sheet still in the health check'; end if;
  execute 'create or replace view public.v_pipeline_health_live as ' || d;
end $do$;

create or replace view public.v_xero_bill_match as
with pi as materialized (
  select p.id, p.source_id, public.canonical_supplier(p.supplier) as can, public.norm_invoice_no(p.invoice_number) as nno, p.invoice_date
    from public.processed_invoices p
   where coalesce(p.note, '') not like 'DUPLICATE%' and coalesce(p.note, '') not like 'STATEMENT%' and coalesce(p.note, '') not like 'SUPPORTING%'
), m as materialized (
  select c.contact_id, c.supplier, c.expense_type, c.department, public.canonical_supplier(c.supplier) as can
    from public.xero_contact_map c
), x as materialized (
  select b.*, public.norm_invoice_no(b.bill_number) as nno
    from public.xero_bills b where coalesce(b.status, '') <> all (array['DELETED', 'VOIDED'])
), num as (       -- first invoice for each supplier + number
  select distinct on (can, nno) can, nno, id, source_id from pi where nno is not null order by can, nno, id
), day_any as (   -- first invoice for each supplier + date (used when the bill has no number)
  select distinct on (can, invoice_date) can, invoice_date, id, source_id from pi order by can, invoice_date, id
), day_nonum as ( -- the same, only invoices with no number (used when the bill has one)
  select distinct on (can, invoice_date) can, invoice_date, id, source_id from pi where nno is null order by can, invoice_date, id
), hit as (
  select x.bill_id, x.bill_date, x.contact_name, m.supplier, m.expense_type, m.department, x.bill_number, x.amount_net, x.amount_total,
         x.status, x.has_attachments, a.bill_id as ack_id, a.reason, n.id as num_id,
         coalesce(n.id, da.id, dn.id) as pid,
         case when n.id is not null then n.source_id when da.id is not null then da.source_id else dn.source_id end as sid
    from x
    left join m on m.contact_id = x.contact_id
    left join public.xero_bill_ack a on a.bill_id = x.bill_id
    left join num n on n.can = m.can and n.nno = x.nno
    left join day_any da on n.id is null and x.nno is null and da.can = m.can and da.invoice_date = x.bill_date
    left join day_nonum dn on n.id is null and x.nno is not null and dn.can = m.can and dn.invoice_date = x.bill_date
)
select bill_id, bill_date, contact_name, supplier, expense_type, department, bill_number, amount_net, amount_total, status, has_attachments,
       pid as processed_invoice_id, sid as source_id,
       case when num_id is not null then 'invoice_number' when pid is not null then 'supplier_date' end as matched_on,
       case when expense_type is null then 'unclassified'
            when expense_type = 'ignore' then 'ignored'
            when expense_type = 'non_stock' then 'non_stock'
            when pid is not null then 'ingested'
            when ack_id is not null then 'acknowledged'
            when bill_date < date '2026-07-07' then 'pre_pipeline'
            when bill_date >= current_date - 3 then 'pending'
            else 'not_ingested' end as ingest_status,
       reason as ack_reason
  from hit;

select cron.alter_job((select jobid from cron.job where jobname = 'pipeline-health-capture'),
  command := 'set statement_timeout = ''60s''; select public.pipeline_health_capture();');
revoke all on public.v_xero_bill_match, public.v_pipeline_health_live from public, anon, authenticated;
commit;
