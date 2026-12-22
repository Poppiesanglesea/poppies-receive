-- Puts back both views as they were live on 23 Dec 2026. The full check can then crash the database again: also run
--   select cron.unschedule('pipeline-health-capture');
begin;
create or replace view public.v_pipeline_health_live as
 SELECT core.sort,
    core.check_name,
    core.detail,
    core.status,
    core.metric
   FROM ( WITH base AS (
                 SELECT q.sort,
                    q.check_name,
                    q.detail,
                    q.status,
                    q.metric
                   FROM ( WITH unmapped AS MATERIALIZED (
                                 SELECT count(*) AS n,
                                    COALESCE(round(sum(v_sales_unmapped_live.revenue_90d)), 0::numeric) AS rev
                                   FROM v_sales_unmapped_live
                                ), backlog AS MATERIALIZED (
                                 SELECT ( SELECT count(*) AS count
   FROM v_ingest_backlog_lines) AS n,
                                    ( SELECT COALESCE(round(sum(v_ingest_backlog.value_never_booked)), 0::numeric) AS "coalesce"
   FROM v_ingest_backlog) AS val
                                ), neg AS MATERIALIZED (
                                 SELECT count(*) AS n
                                   FROM v_stock_on_hand
                                  WHERE v_stock_on_hand.on_hand_base < 0::numeric
                                ), placeholder AS MATERIALIZED (
                                 SELECT count(*) AS n
                                   FROM v_placeholder_costs
                                ), sheet AS MATERIALIZED (
                                 SELECT snap.held,
                                    snap.need_count,
                                    snap.as_at
                                   FROM ( SELECT count(*) FILTER (WHERE o.order_hold_reason IS NOT NULL) AS held,
    count(*) FILTER (WHERE o.order_hold_reason ~~ 'negative%'::text) AS need_count,
    ( SELECT max(m.built_at) AS max
     FROM order_sheet_snapshot_meta m) AS as_at
   FROM order_sheet_snapshot o) snap
                                  WHERE (( SELECT max(m.built_at) AS max
   FROM order_sheet_snapshot_meta m)) >= (now() - '01:00:00'::interval)
                                UNION ALL
                                 SELECT live.held,
                                    live.need_count,
                                    live.as_at
                                   FROM ( SELECT count(*) FILTER (WHERE v_supplier_order_sheet.order_hold_reason IS NOT NULL) AS held,
    count(*) FILTER (WHERE v_supplier_order_sheet.order_hold_reason ~~ 'negative%'::text) AS need_count,
    now() AS as_at
   FROM v_supplier_order_sheet) live
                                  WHERE NOT COALESCE((( SELECT max(m.built_at) AS max
   FROM order_sheet_snapshot_meta m)) >= (now() - '01:00:00'::interval), false)
                                ), weather AS MATERIALIZED (
                                 SELECT count(*) AS n
                                   FROM cron.job_run_details d
                                     JOIN cron.job j ON j.jobid = d.jobid
                                  WHERE j.jobname ~~ 'refresh_weather%'::text AND d.status = 'failed'::text AND d.start_time > COALESCE(( SELECT max(d2.start_time) AS max
   FROM cron.job_run_details d2
     JOIN cron.job j2 ON j2.jobid = d2.jobid
  WHERE j2.jobname ~~ 'refresh_weather%'::text AND d2.status = 'succeeded'::text), '-infinity'::timestamp with time zone)
                                ), dbl AS MATERIALIZED (
                                 SELECT count(*) AS total,
                                    count(*) FILTER (WHERE v_double_depleted_orders.last_write > (now() - '7 days'::interval)) AS recent,
                                    max(v_double_depleted_orders.last_write) AS last_write
                                   FROM v_double_depleted_orders
                                ), refunds AS MATERIALIZED (
                                 SELECT count(*) AS n
                                   FROM stock_ledger
                                  WHERE stock_ledger.source ~~ '%:refund%'::text AND stock_ledger.occurred_at > (now() - '30 days'::interval)
                                ), onboarding AS MATERIALIZED (
                                 SELECT count(*) FILTER (WHERE v_supplier_onboarding_gaps.gap ~~ 'NEW SUPPLIER%'::text) AS new_s,
                                    count(*) FILTER (WHERE v_supplier_onboarding_gaps.gap ~~ 'NO ORDER SCHEDULE%'::text) AS no_sched,
                                    count(*) FILTER (WHERE v_supplier_onboarding_gaps.gap ~~ 'PARSE ARTEFACT%'::text) AS parse_art
                                   FROM v_supplier_onboarding_gaps
                                ), retailpar AS MATERIALIZED (
                                 SELECT count(*) FILTER (WHERE si.auto_reorder IS TRUE) AS n,
                                    count(*) FILTER (WHERE si.auto_reorder IS NOT TRUE) AS manual_n
                                   FROM v_retail_needs_par rp
                                     JOIN stock_items si ON si.id = rp.stock_item_id
                                ), unm AS MATERIALIZED (
                                 SELECT count(*) FILTER (WHERE u0.qty IS NULL) AS qnull,
                                    count(*) FILTER (WHERE u0.seen_at > (now() - '24:00:00'::interval)) AS lines24
                                   FROM v_ingest_unmatched_open u0
                                ), intake AS MATERIALIZED (
                                 SELECT ( SELECT count(*) AS count
   FROM v_intake_new_suppliers
  WHERE v_intake_new_suppliers.is_fresh) AS fresh,
                                    ( SELECT unm.lines24
   FROM unm) AS lines24
                                ), labour AS MATERIALIZED (
                                 SELECT COALESCE(string_agg(((t.area || ' to '::text) || to_char(t.mx::timestamp with time zone, 'DD Mon'::text)) ||
CASE
 WHEN t.mx < (CURRENT_DATE - 35) THEN ' (coverage unconfirmed)'::text
 ELSE ''::text
END, ', '::text ORDER BY t.area), 'no labour data'::text) AS detail,
                                    count(*) FILTER (WHERE t.mx < (CURRENT_DATE - 14)) AS stale_active
                                   FROM ( SELECT labour_daily.area,
    max(labour_daily.cal_date) AS mx
   FROM labour_daily
  GROUP BY labour_daily.area) t
                                ), quiet AS MATERIALIZED (
                                 SELECT count(*) AS n,
                                    string_agg(((((v_supplier_quiet.supplier || ' ('::text) || v_supplier_quiet.days_silent) || 'd, usually every '::text) || v_supplier_quiet.avg_gap_days) || 'd)'::text, ', '::text ORDER BY v_supplier_quiet.days_silent DESC) AS names
                                   FROM v_supplier_quiet
                                ), pricing AS MATERIALIZED (
                                 SELECT ( SELECT max(engine_runs.ran_at) AS max
   FROM engine_runs
  WHERE engine_runs.notes ~~ 'NIGHTLY_CLOSE%'::text) AS last_close,
                                    ( SELECT count(*) AS count
   FROM retail_price_proposal
  WHERE retail_price_proposal.status = 'pending'::text) AS pending,
                                    ( SELECT count(*) AS count
   FROM retail_price_proposal
  WHERE retail_price_proposal.status = 'pending'::text AND retail_price_proposal.detected_at < (now() - '3 days'::interval)) AS pending_stale,
                                    ( SELECT count(*) AS count
   FROM v_shelf_label_worklist
  WHERE v_shelf_label_worklist.days_waiting > 3) AS labels_stale
                                ), deptcheck AS MATERIALIZED (
                                 SELECT count(*) AS n
                                   FROM processed_invoices pi
                                  WHERE pi.department IS NULL AND pi.processed_at > (( SELECT COALESCE(min(p2.processed_at), now()) AS "coalesce"
   FROM processed_invoices p2
  WHERE p2.department IS NOT NULL))
                                ), weights AS MATERIALIZED (
                                 SELECT count(*) AS n,
                                    string_agg(si.name, ', '::text ORDER BY si.name) AS names
                                   FROM square_sync_map ssm
                                     JOIN stock_items si ON si.id = ssm.stock_item_id
                                     JOIN square_sales_map sm ON sm.square_variation_id = ssm.square_variation_id AND sm.active
                                  WHERE sm.retail_units_base <> si.grams_per_count_unit AND (sm.note ~~* '%estimate%'::text OR (EXISTS ( SELECT 1
   FROM supplier_unit_packs up
     JOIN supplier_product_map m ON m.id = up.map_id
  WHERE m.stock_item_id = si.id AND up.is_estimate)))
                                )
                         SELECT 1 AS sort,
                            'Unmapped sales (90d)'::text AS check_name,
                            ((unmapped.n::text || ' buttons, $'::text) || unmapped.rev::text) || ' booking revenue with no stock movement'::text AS detail,
                                CASE
                                    WHEN unmapped.rev > 5000::numeric THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS status,
                            unmapped.rev AS metric
                           FROM unmapped
                        UNION ALL
                         SELECT 2,
                            'Invoice lines never booked'::text AS text,
                            ((((('Known-quantity subtotal $'::text || backlog.val::text) || '; '::text) || backlog.n::text) || ' distinct lines; '::text) || ((( SELECT unm.qnull
                                   FROM unm))::text)) || ' rows with unknown quantity/value; tax unverified'::text,
                                CASE
                                    WHEN backlog.val > 1000::numeric OR (( SELECT unm.qnull
                                       FROM unm)) > 0 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            backlog.val
                           FROM backlog
                        UNION ALL
                         SELECT 3,
                            'Negative on-hand'::text AS text,
                            neg.n::text || ' items below zero'::text,
                                CASE
                                    WHEN neg.n > 20 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            neg.n::numeric AS n
                           FROM neg
                        UNION ALL
                         SELECT 4,
                            'Placeholder / parked costs'::text AS text,
                            placeholder.n::text || ' items with no real price'::text,
                                CASE
                                    WHEN placeholder.n > 0 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            placeholder.n::numeric AS n
                           FROM placeholder
                        UNION ALL
                         SELECT 5,
                            'Order sheet held lines'::text AS text,
                            ((((sheet.held::text || ' lines held ('::text) || sheet.need_count::text) || ' need a count)'::text) || ' — order sheet as at '::text) || to_char((sheet.as_at AT TIME ZONE 'Australia/Melbourne'::text), 'HH24:MI'::text),
                                CASE
                                    WHEN sheet.need_count > 20 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            sheet.need_count::numeric AS need_count
                           FROM sheet
                        UNION ALL
                         SELECT 6,
                            'Weather job failures (since last success)'::text AS text,
                            weather.n::text || ' failed run(s) since last success'::text,
                                CASE
                                    WHEN weather.n > 0 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            weather.n::numeric AS n
                           FROM weather
                        UNION ALL
                         SELECT 7,
                            'Double-depleted orders'::text AS text,
                                CASE
                                    WHEN dbl.total = 0 THEN '0 orders'::text
                                    ELSE (dbl.total::text || ' orders, last on '::text) || to_char((dbl.last_write AT TIME ZONE 'Australia/Melbourne'::text), 'DD Mon'::text)
                                END || ' (idempotency is caller-side via processed_orders)'::text,
                                CASE
                                    WHEN dbl.recent > 0 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            dbl.recent::numeric AS recent
                           FROM dbl
                        UNION ALL
                         SELECT 8,
                            'Retail refunds restored (30d)'::text AS text,
                            refunds.n::text || ' returned lines (cafe refunds stay depleted by design)'::text,
                            'ok'::text AS text,
                            refunds.n::numeric AS n
                           FROM refunds
                        UNION ALL
                         SELECT 9,
                            'Suppliers not set up'::text AS text,
                            ((((onboarding.new_s::text || ' new, '::text) || onboarding.no_sched::text) || ' ordering on default lead times, '::text) || onboarding.parse_art::text) || ' parse artefacts'::text,
                                CASE
                                    WHEN onboarding.no_sched > 0 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            onboarding.no_sched::numeric AS no_sched
                           FROM onboarding
                        UNION ALL
                         SELECT 10,
                            'Retail items with no par and no signal'::text AS text,
                            ((('Auto-reorder scope v2: '::text || retailpar.n::text) || ' enabled items without par or recent sales signal; '::text) || retailpar.manual_n::text) || ' manual items excluded from warning'::text,
                                CASE
                                    WHEN retailpar.n > 0 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            retailpar.n::numeric AS n
                           FROM retailpar
                        UNION ALL
                         SELECT 11,
                            'New intake needing a decision'::text AS text,
                            ((intake.fresh::text || ' new supplier(s), '::text) || intake.lines24::text) || ' new unmapped line(s) in 24h'::text,
                                CASE
                                    WHEN intake.fresh > 0 THEN 'alert'::text
                                    WHEN intake.lines24 > 0 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            intake.fresh::numeric AS fresh
                           FROM intake
                        UNION ALL
                         SELECT 12,
                            'Labour coverage'::text AS text,
                            labour.detail,
                                CASE
                                    WHEN labour.stale_active > 0 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            labour.stale_active::numeric AS stale_active
                           FROM labour
                        UNION ALL
                         SELECT 13,
                            'Suppliers gone quiet'::text AS text,
                                CASE
                                    WHEN quiet.n = 0 THEN '0'::text
                                    ELSE (quiet.n::text || ' supplier(s): '::text) || quiet.names
                                END || ' past their normal invoicing gap'::text,
                                CASE
                                    WHEN quiet.n > 0 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            quiet.n::numeric AS n
                           FROM quiet
                        UNION ALL
                         SELECT 14,
                            'Pricing engine'::text AS text,
                            ((((((
                                CASE
                                    WHEN pricing.last_close IS NULL THEN 'never run'::text
                                    ELSE 'last close '::text || to_char((pricing.last_close AT TIME ZONE 'Australia/Melbourne'::text), 'DD Mon HH24:MI'::text)
                                END || ', '::text) || pricing.pending::text) || ' awaiting approval ('::text) || pricing.pending_stale::text) || ' older than 3 days), '::text) || pricing.labels_stale::text) || ' shelf label(s) waiting more than 3 days [latest-active-labels-v2]'::text,
                                CASE
                                    WHEN pricing.last_close IS NULL OR pricing.last_close < (now() - '36:00:00'::interval) THEN 'alert'::text
                                    WHEN pricing.pending_stale > 0 OR pricing.labels_stale > 0 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            (pricing.pending_stale + pricing.labels_stale)::numeric AS "numeric"
                           FROM pricing
                        UNION ALL
                         SELECT 15,
                            'Shelf lines priced on an estimated weight'::text AS text,
                                CASE
                                    WHEN weights.n = 0 THEN '0'::text
                                    ELSE (weights.n::text || ': '::text) || weights.names
                                END || ' — weigh one and clear is_estimate'::text,
                                CASE
                                    WHEN weights.n > 0 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            weights.n::numeric AS n
                           FROM weights
                        UNION ALL
                         SELECT 16,
                            'Invoices booked without a department'::text AS text,
                            deptcheck.n::text || ' invoice(s) recorded with no department since the engine began sending one'::text,
                                CASE
                                    WHEN deptcheck.n > 0 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            deptcheck.n::numeric AS n
                           FROM deptcheck
                        UNION ALL
                         SELECT 17,
                            'Xero stock bills never ingested'::text AS text,
                            ((((xg.n::text || ' bill(s), $'::text) || xg.amt::text) || ' net'::text) ||
                                CASE
                                    WHEN xg.n > 0 THEN (' — oldest '::text || xg.oldest::text) || '. See v_xero_ingest_gaps; ack in xero_bill_ack if booked another way'::text
                                    ELSE ''::text
                                END) ||
                                CASE
                                    WHEN xg.fetched IS NULL OR xg.fetched < (now() - '9 days'::interval) THEN (' · Xero mirror stale (last fetch '::text || COALESCE(xg.fetched::date::text, 'never'::text)) || ')'::text
                                    ELSE ''::text
                                END,
                                CASE
                                    WHEN xg.n > 0 OR xg.fetched IS NULL OR xg.fetched < (now() - '9 days'::interval) THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            xg.n::numeric AS n
                           FROM ( SELECT g.n,
                                    g.amt,
                                    g.oldest,
                                    ( SELECT max(xero_bills.fetched_at) AS max
   FROM xero_bills) AS fetched
                                   FROM ( SELECT count(*) AS n,
    COALESCE(round(sum(xg0.amount_net)), 0::numeric) AS amt,
    min(xg0.bill_date) AS oldest
   FROM v_xero_ingest_gaps xg0) g) xg
                        UNION ALL
                         SELECT 18,
                            'Invoice totals don''t match'::text AS text,
                            ((tc.n::text || ' invoice(s) where the lines don''t add up to the printed or Xero total'::text) ||
                                CASE
                                    WHEN tc.n > 0 THEN (((' ($'::text || tc.amt::text) || ' apart in all) — '::text) || array_to_string(tc.ex[1:2], ', '::text)) || '. See v_invoice_totals_check; ack in invoice_totals_ack once checked'::text
                                    ELSE ''::text
                                END) || ((((' · printed totals captured on '::text || tc.cap::text) || ' of '::text) || tc.since::text) || ' invoices since 7 Oct'::text),
                                CASE
                                    WHEN tc.n > 0 THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS "case",
                            tc.n::numeric AS n
                           FROM ( SELECT count(*) FILTER (WHERE c.status = ANY (ARRAY['printed_total_mismatch'::text, 'xero_mismatch'::text, 'printed_maths_off'::text])) AS n,
                                    COALESCE(round(sum(abs(COALESCE(c.diff_vs_printed, c.diff_vs_xero))) FILTER (WHERE c.status = ANY (ARRAY['printed_total_mismatch'::text, 'xero_mismatch'::text, 'printed_maths_off'::text])), 2), 0::numeric) AS amt,
                                    array_agg((c.supplier || ' '::text) || COALESCE(c.invoice_number, c.invoice_date::text) ORDER BY (abs(COALESCE(c.diff_vs_printed, c.diff_vs_xero, 0::numeric))) DESC) FILTER (WHERE c.status = ANY (ARRAY['printed_total_mismatch'::text, 'xero_mismatch'::text, 'printed_maths_off'::text])) AS ex,
                                    count(*) FILTER (WHERE c.processed_at >= '2026-10-07 00:00:00+11'::timestamp with time zone AND c.printed_ex_gst IS NOT NULL) AS cap,
                                    count(*) FILTER (WHERE c.processed_at >= '2026-10-07 00:00:00+11'::timestamp with time zone) AS since
                                   FROM v_invoice_totals_check c) tc
                        UNION ALL
                         SELECT 19,
                            'Xero sync'::text AS text,
                                CASE
                                    WHEN xs.n = 0 THEN 'Xero sync has not run yet'::text
                                    ELSE (((('Last successful 3-hourly sync '::text || to_char((xs.oldest_ok AT TIME ZONE 'Australia/Melbourne'::text), 'Dy DD Mon HH24:MI'::text)) || COALESCE(' · failing: '::text || xs.bad, ''::text)) || ' · Xero connection last refreshed '::text) || COALESCE(to_char((xo.upd AT TIME ZONE 'Australia/Melbourne'::text), 'DD Mon'::text), 'never'::text)) || ' (lapses after ~60 days unused; re-connect with xero_connect_link())'::text
                                END AS detail,
                                CASE
                                    WHEN xs.n = 0 OR xs.bad IS NOT NULL OR xs.oldest_ok < (now() - '07:00:00'::interval) OR xo.upd IS NULL OR xo.upd < (now() - '7 days'::interval) THEN 'warn'::text
                                    ELSE 'ok'::text
                                END AS status,
                            round(EXTRACT(epoch FROM now() - xs.oldest_ok) / 3600.0, 1) AS hours_since_ok
                           FROM ( SELECT count(*) AS n,
                                    min(s.last_ok_at) AS oldest_ok,
                                    string_agg((s.entity || ' '::text) || COALESCE(s.last_status, '?'::text), ', '::text) FILTER (WHERE s.last_status IS DISTINCT FROM 'ok'::text) AS bad
                                   FROM xero_sync_state s) xs,
                            ( SELECT max(o.updated_at) AS upd
                                   FROM xero_oauth o) xo) q
                )
         SELECT base.sort,
            base.check_name,
            base.detail,
            base.status,
            base.metric
           FROM base
          ORDER BY base.sort) core
UNION ALL
 SELECT 20 AS sort,
    'Invoice reader queue'::text AS check_name,
        CASE
            WHEN q.n = 0 THEN 'Nothing stuck in the invoice reader queue'::text
            ELSE ((((((q.n || ' stuck: '::text) || COALESCE(q.stale_received, 0::bigint)) || ' waiting >2h, '::text) || COALESCE(q.old_held, 0::bigint)) || ' held >3 days, '::text) || COALESCE(q.errs, 0::bigint)) || ' errors'::text
        END AS detail,
        CASE
            WHEN q.n = 0 THEN 'ok'::text
            ELSE 'warn'::text
        END AS status,
    q.n::numeric AS metric
   FROM ( SELECT count(*) FILTER (WHERE (invoice_ingest_queue.status = ANY (ARRAY['received'::text, 'extracted'::text])) AND invoice_ingest_queue.updated_at < (now() - '02:00:00'::interval)) AS stale_received,
            count(*) FILTER (WHERE invoice_ingest_queue.status = 'held'::text AND invoice_ingest_queue.updated_at < (now() - '3 days'::interval)) AS old_held,
            count(*) FILTER (WHERE invoice_ingest_queue.status = 'error'::text AND invoice_ingest_queue.updated_at > (now() - '7 days'::interval)) AS errs,
            count(*) FILTER (WHERE (invoice_ingest_queue.status = ANY (ARRAY['received'::text, 'extracted'::text])) AND invoice_ingest_queue.updated_at < (now() - '02:00:00'::interval) OR invoice_ingest_queue.status = 'held'::text AND invoice_ingest_queue.updated_at < (now() - '3 days'::interval) OR invoice_ingest_queue.status = 'error'::text AND invoice_ingest_queue.updated_at > (now() - '7 days'::interval)) AS n
           FROM invoice_ingest_queue) q
UNION ALL
 SELECT 21 AS sort,
    'Delivery jobs (staff app)'::text AS check_name,
        CASE
            WHEN q.n = 0 THEN 'No delivery jobs over a day old'::text
            ELSE ((((((q.n || ' delivery job(s) over a day old: '::text) || q.staff) || ' for staff (tags/counts), '::text) || q.josh) || ' price decision(s) for Josh, '::text) || q.newp) || ' new product(s) to set up'::text
        END AS detail,
        CASE
            WHEN q.n = 0 THEN 'ok'::text
            ELSE 'warn'::text
        END AS status,
    q.n::numeric AS metric
   FROM ( SELECT count(*) FILTER (WHERE t.status = 'open'::text AND (t.kind = ANY (ARRAY['tag'::text, 'count'::text]))) AS staff,
            count(*) FILTER (WHERE t.status = 'open'::text AND (t.kind = ANY (ARRAY['hold'::text, 'noprice'::text, 'boxsize'::text]))) AS josh,
            count(*) FILTER (WHERE t.status = 'escalated'::text AND u.resolved_at IS NULL) AS newp,
            count(*) FILTER (WHERE t.status = 'open'::text OR t.status = 'escalated'::text AND u.resolved_at IS NULL) AS n
           FROM delivery_tasks t
             LEFT JOIN ingest_unmatched u ON u.id = t.unmatched_id
          WHERE t.created_at < (now() - '24:00:00'::interval) AND NOT delivery_is_test(t.source_id)) q
  ORDER BY 1;

create or replace view public.v_xero_bill_match as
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
select cron.alter_job((select jobid from cron.job where jobname = 'pipeline-health-capture'),
  command := 'set statement_timeout = ''3min''; select public.pipeline_health_capture();');
commit;
