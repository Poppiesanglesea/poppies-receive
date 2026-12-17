-- 20270108_owner_attention (17 Dec 2026, Claude). STAGED: not applied. Read only.
-- One compact owner summary for the Josh tab: GET /owner/attention (delivery-app v51, owner key checked before any DB call).
-- Five sections, each {state: ok | attention | unavailable, count, items[<=5], note}. Each is read inside its own
-- exception block, so a failed or missing source says "unavailable" and never reads as all clear.
--   claims      supplier_claims not closed (same rule as the Supplier claims button).
--   pricing     open hold/noprice delivery tasks (Josh's price decisions) + pricing-engine proposals pending > 3 days.
--   overdue     delivery_aged_jobs(4): staff tag/count jobs open 4+ Melbourne days (holds are never in it, so no overlap).
--   automations latest cron run failed in the last 24 h, Square sync older than 75 min, Xero sync / invoice reader /
--               weather health not ok. "Delivery jobs" and "Pricing engine" health rows are left out: they repeat the
--               overdue and pricing sections.
--   unusual     yesterday's Square sales vs the same weekday over the 4 weeks before (outside 50%..200%), and waste,
--               adjustment or stocktake movements in the last 48 h bigger than 7 days of that item's sales.
-- Rollback: db/rollback/20270108_owner_attention_rollback.sql. Local test: db/tests/owner_attention_local.sql.
do $$ begin
  if to_regprocedure('public.owner_attention(timestamptz)') is not null then raise exception 'owner_attention refused: already applied'; end if;
  if to_regclass('public.supplier_claims') is null or to_regclass('public.delivery_tasks') is null
     or to_regclass('public.retail_price_proposal') is null or to_regclass('public.square_poll_log') is null
     or to_regclass('public.stock_ledger') is null or to_regclass('public.square_orders') is null
     or to_regclass('public.square_order_lines') is null or to_regclass('public.v_pipeline_health') is null
     or to_regprocedure('public.delivery_aged_jobs(integer, timestamp with time zone)') is null then
    raise exception 'owner_attention refused: a source is missing';
  end if;
end $$;

create function public.owner_attention(p_now timestamptz default now()) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_today date := (p_now at time zone 'Australia/Melbourne')::date;
  v_claims jsonb; v_pricing jsonb; v_overdue jsonb; v_auto jsonb; v_unusual jsonb;
  v_n int; v_m int; v_items jsonb; v_j jsonb; v_poll timestamptz; v_y numeric; v_avg numeric; v_wk int;
  na constant jsonb := jsonb_build_object('state', 'unavailable', 'count', null, 'items', '[]'::jsonb);
begin
  begin
    select count(*), coalesce(jsonb_agg(x) filter (where rn <= 5), '[]') into v_n, v_items from (
      select row_number() over (order by c.reported_at) rn,
             jsonb_build_object('supplier', c.supplier, 'what', left(coalesce(c.description, ''), 80), 'kind', c.kind,
               'age_days', v_today - (c.reported_at at time zone 'Australia/Melbourne')::date) x
        from public.supplier_claims c where c.status is distinct from 'closed') q;
    v_claims := jsonb_build_object('state', case when v_n > 0 then 'attention' else 'ok' end, 'count', v_n, 'items', v_items);
  exception when others then v_claims := na; end;

  begin
    select count(*), coalesce(jsonb_agg(x) filter (where rn <= 5), '[]') into v_n, v_items from (
      select row_number() over (order by t.created_at) rn,
             jsonb_build_object('supplier', t.supplier, 'what', left(coalesce(t.info->>'name', t.info->>'description', ''), 80),
               'kind', t.kind, 'age_days', v_today - (t.created_at at time zone 'Australia/Melbourne')::date) x
        from public.delivery_tasks t where t.status = 'open' and t.kind in ('hold', 'noprice')) q;
    select count(*) into v_m from public.retail_price_proposal p where p.status = 'pending' and p.detected_at < p_now - interval '3 days';
    v_pricing := jsonb_build_object('state', case when v_n > 0 or v_m > 0 then 'attention' else 'ok' end, 'count', v_n,
      'engine_pending_over_3_days', v_m, 'items', v_items);
  exception when others then v_pricing := na; end;

  begin
    v_j := public.delivery_aged_jobs(4, p_now);
    select count(*), coalesce(jsonb_agg(x) filter (where rn <= 5), '[]') into v_n, v_items from (
      select row_number() over (order by (j->>'age_days')::int desc) rn,
             jsonb_build_object('supplier', j->>'supplier', 'what', left(coalesce(j->>'name', ''), 80), 'kind', j->>'kind',
               'age_days', (j->>'age_days')::int, 'id', (j->>'id')::bigint, 'source_id', j->>'source_id') x
        from jsonb_array_elements(coalesce(v_j->'jobs', '[]')) j where j->>'kind' in ('tag', 'count')) q;
    v_n := greatest(v_n, coalesce((v_j->>'total')::int, 0));
    v_overdue := jsonb_build_object('state', case when v_n > 0 then 'attention' else 'ok' end, 'count', v_n, 'items', v_items);
  exception when others then v_overdue := na; end;

  begin
    v_items := '[]';
    select max(ran_at) into v_poll from public.square_poll_log
     where status = 'ok' and not coalesce(partial, false) and not coalesce(dry_run, false);
    if v_poll is null or v_poll < p_now - interval '75 minutes' then
      v_items := v_items || jsonb_build_array(jsonb_build_object('what', 'Square sales sync',
        'detail', case when v_poll is null then 'no good sync found' else 'last good sync ' ||
          to_char(v_poll at time zone 'Australia/Melbourne', 'Dy DD Mon HH12:MI am') end));
    end if;
    if to_regclass('cron.job_run_details') is not null then
      select v_items || coalesce(jsonb_agg(jsonb_build_object('what', jobname, 'detail', 'last run failed ' ||
               to_char(start_time at time zone 'Australia/Melbourne', 'Dy DD Mon HH12:MI am'))), '[]')
        into v_items from (
          select distinct on (j.jobname) j.jobname, d.status, d.start_time
            from cron.job_run_details d join cron.job j on j.jobid = d.jobid
           where d.start_time > p_now - interval '24 hours' and j.active
           order by j.jobname, d.start_time desc) last where last.status = 'failed';
    end if;
    select v_items || coalesce(jsonb_agg(jsonb_build_object('what', check_name, 'detail', left(detail, 120))), '[]') into v_items
      from public.v_pipeline_health
     where check_name in ('Xero sync', 'Invoice reader queue', 'Weather job failures (since last success)') and status <> 'ok';
    v_n := jsonb_array_length(v_items);
    v_auto := jsonb_build_object('state', case when v_n > 0 then 'attention' else 'ok' end, 'count', v_n, 'items', v_items);
  exception when others then v_auto := na; end;

  begin
    v_items := '[]';
    select max(ran_at) into v_poll from public.square_poll_log
     where status = 'ok' and not coalesce(partial, false) and not coalesce(dry_run, false);
    if v_poll is not null and (v_poll at time zone 'Australia/Melbourne')::date >= v_today then   -- yesterday fully synced
      select coalesce(sum(case when d = v_today - 1 then s end), 0), avg(s) filter (where d < v_today - 1), count(*) filter (where d < v_today - 1)
        into v_y, v_avg, v_wk from (
          select v_today - k d, (select coalesce(sum(l.total_cents), 0) from public.square_orders o
                                join public.square_order_lines l on l.square_order_id = o.square_order_id
                               where o.state = 'COMPLETED'
                                 and o.created_at >= ((v_today - k)::timestamp at time zone 'Australia/Melbourne')
                                 and o.created_at <  ((v_today - k + 1)::timestamp at time zone 'Australia/Melbourne')) s
            from generate_series(1, 29, 7) k) w;   -- yesterday and the same weekday 1..4 weeks before
      if v_wk = 4 and v_avg > 0 and (v_y < v_avg * 0.5 or v_y > v_avg * 2) then
        v_items := v_items || jsonb_build_array(jsonb_build_object('what', 'Square sales yesterday',
          'detail', round(v_y / 100) || ' dollars vs about ' || round(v_avg / 100) || ' on the same weekday',
          'yesterday_cents', v_y::bigint, 'usual_cents', round(v_avg)::bigint));
      end if;
    else
      v_wk := null;   -- sales part can't be judged; stock part still runs
    end if;
    select v_items || coalesce(jsonb_agg(x), '[]') into v_items from (
      select jsonb_build_object('what', left(si.name, 80), 'stock_item_id', l.stock_item_id, 'kind', l.movement_type,
               'detail', l.movement_type || ' of ' || abs(l.qty_base)::text || ' vs about ' || round(r.daily * 7)::text || ' sold a week',
               'when', l.occurred_at) x
        from public.stock_ledger l
        join public.stock_items si on si.id = l.stock_item_id
        join lateral (select -sum(s.qty_base) / 28.0 daily from public.stock_ledger s
                       where s.stock_item_id = l.stock_item_id and s.movement_type = 'sale'
                         and s.occurred_at >= p_now - interval '28 days') r on r.daily > 0
       where l.movement_type in ('waste', 'adjustment', 'stocktake') and l.occurred_at >= p_now - interval '48 hours'
         and abs(l.qty_base) > r.daily * 7
       order by abs(l.qty_base) / r.daily desc limit 5) q;
    v_n := jsonb_array_length(v_items);
    v_unusual := jsonb_build_object('state', case when v_n > 0 then 'attention' else 'ok' end, 'count', v_n, 'items', v_items,
      'sales_checked', v_wk is not null);
  exception when others then v_unusual := na; end;

  return jsonb_build_object('ok', true, 'as_of', p_now, 'claims', v_claims, 'pricing', v_pricing, 'overdue', v_overdue,
    'automations', v_auto, 'unusual', v_unusual);
end $$;

revoke all on function public.owner_attention(timestamptz) from public, anon, authenticated;
grant execute on function public.owner_attention(timestamptz) to service_role;
