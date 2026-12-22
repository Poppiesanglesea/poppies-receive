-- 20270120_owner_attention_costs_cafe (21 Dec 2026, Claude; Josh's picks 4 and 5 of the data review). STAGED: not applied.
-- Adds two sections to owner_attention() (Josh tab > Needs your attention; delivery-app v53 passes them through):
--   costs  Cost up, shelf price not changed: retail items whose preferred supplier's pack cost rose 5%+ (at most 3x) in
--          the last 90 days, with no shelf price change since and no pricing-engine proposal. Produce and meat left out.
--          21 Dec 2026 read-only check: about 11 Grocer items (e.g. three General Wholefoods pastas +18% on 11 Nov).
--   cafe   Monthly café margin review, 1st to 7th of each month: café dishes over their food-cost target in the last
--          28 days (reporting.item_margin_28d), biggest shortfall first, with the price that would hit the target.
--          21 Dec 2026: 16 dishes, Egg & Bacon Roll ~$437 and Mediterranean Toastie ~$253 short (toastie flagged as a
--          likely recipe-costing problem).
-- Read only. Each section has its own exception block, so a failure says "unavailable", never all clear.
-- Replaces the 20270108 body (md5 e538f891...) only; backs it up as 'pre-owner-attention-v2-2026-12-21'.
-- Rollback: db/rollback/20270120_owner_attention_costs_cafe_rollback.sql. Local test: db/tests/data_review_local.sh.
insert into function_backup (label, fn_name, signature, definition)
select 'pre-owner-attention-v2-2026-12-21', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p where p.oid = 'public.owner_attention(timestamptz)'::regprocedure
   and not exists (select 1 from function_backup b where b.label = 'pre-owner-attention-v2-2026-12-21');

do $$ begin
  if (select md5(prosrc) from pg_proc where oid = 'public.owner_attention(timestamptz)'::regprocedure) <> 'e538f891397729327c17359b33e6a34f' then
    raise exception 'owner_attention has changed since this migration was written (or is already v2); not applied';
  end if;
  if to_regclass('public.costing_settings') is null or to_regclass('public.supplier_prices') is null
     or to_regclass('public.retail_price_history') is null or to_regclass('reporting.item_margin_28d') is null then
    raise exception 'owner_attention v2 refused: a source is missing';
  end if;
end $$;

create or replace function public.owner_attention(p_now timestamptz default now()) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_today date := (p_now at time zone 'Australia/Melbourne')::date;
  v_claims jsonb; v_pricing jsonb; v_overdue jsonb; v_auto jsonb; v_unusual jsonb;
  v_costs jsonb; v_cafe jsonb; v_cost_pct numeric;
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

  -- costs (21 Dec 2026): the preferred supplier's pack cost went up by at least costing_settings.cost_change_alert_pct
  -- (5%) and at most 3x (bigger is almost always a unit mix-up) in the last 90 days, and since that invoice the shelf
  -- price has not changed and the pricing engine has made no proposal for it (pending ones are counted in pricing).
  -- Grocer, Gift Store and Garden; produce (own weekly price sweep) and meat (variable price on purpose) left out.
  begin
    select coalesce((select c.cost_change_alert_pct from public.costing_settings c where c.id = 1), 5) into v_cost_pct;
    select count(*), coalesce(jsonb_agg(x order by rn) filter (where rn <= 5), '[]') into v_n, v_items from (
      select row_number() over (order by r.pct desc, r.name) rn,
             jsonb_build_object('supplier', r.supplier, 'what', left(r.name, 80),
               'detail', 'Pack cost $' || to_char(r.old_c, 'FM999990.00') || ' to $' || to_char(r.new_c, 'FM999990.00')
                         || ' (+' || round(r.pct)::text || '%) from ' || to_char(r.d, 'FMDD Mon') || '. Shelf price not changed since.',
               'age_days', v_today - r.d) x
        from (
          select distinct on (n.stock_item_id) n.stock_item_id, si.name, n.supplier, o.pack_cost old_c, n.pack_cost new_c,
                 n.effective_from d, 100 * (n.pack_cost - o.pack_cost) / o.pack_cost pct
            from (select sp.id, sp.stock_item_id, sp.supplier, sp.pack_grams, sp.pack_cost, sp.effective_from, sp.is_preferred,
                         row_number() over (partition by sp.stock_item_id, sp.supplier, sp.pack_grams
                                            order by sp.effective_from desc, sp.id desc) rn
                    from public.supplier_prices sp
                   where not coalesce(sp.needs_review, false) and sp.pack_grams > 0 and sp.pack_cost > 0) n
            join (select sp.stock_item_id, sp.supplier, sp.pack_grams, sp.pack_cost, sp.effective_from,
                         row_number() over (partition by sp.stock_item_id, sp.supplier, sp.pack_grams
                                            order by sp.effective_from desc, sp.id desc) rn
                    from public.supplier_prices sp
                   where not coalesce(sp.needs_review, false) and sp.pack_grams > 0 and sp.pack_cost > 0) o
              on o.stock_item_id = n.stock_item_id and o.supplier = n.supplier and o.pack_grams = n.pack_grams and o.rn = 2
            join public.stock_items si on si.id = n.stock_item_id
           where n.rn = 1 and n.is_preferred and n.effective_from > o.effective_from
             and n.effective_from between v_today - 90 and v_today
             and n.pack_cost >= o.pack_cost * (1 + v_cost_pct / 100) and n.pack_cost <= o.pack_cost * 3
             and si.department in ('Grocer', 'Gift Store', 'Garden') and si.is_active and not coalesce(si.archived, false)
             and si.category is distinct from 'Produce' and si.category is distinct from 'Meat & Seafood'
             and not exists (select 1 from public.retail_price_history h where h.stock_item_id = n.stock_item_id
                              and (h.changed_at at time zone 'Australia/Melbourne')::date >= n.effective_from)
             and not exists (select 1 from public.retail_price_proposal q where q.stock_item_id = n.stock_item_id
                              and q.status is distinct from 'superseded'
                              and (q.detected_at at time zone 'Australia/Melbourne')::date >= n.effective_from - 1)
           order by n.stock_item_id, 100 * (n.pack_cost - o.pack_cost) / o.pack_cost desc) r) q;
    v_costs := jsonb_build_object('state', case when v_n > 0 then 'attention' else 'ok' end, 'count', v_n, 'items', v_items);
  exception when others then v_costs := na; end;

  -- cafe (21 Dec 2026): monthly café margin review, shown on the 1st to 7th of each Melbourne month. Café dishes whose
  -- food cost over the last 28 days is above their target (reporting.item_margin_28d, sales weighted, ex GST), 5+ sold,
  -- biggest dollar shortfall first. Cost at 2x target or more is flagged as a likely recipe-costing problem.
  -- The rest of the month it is 'ok' with no items and says when the next review is.
  begin
    if extract(day from v_today) > 7 then
      v_cafe := jsonb_build_object('state', 'ok', 'count', 0, 'items', '[]'::jsonb,
        'next_review', (date_trunc('month', v_today) + interval '1 month')::date);
    else
      select count(*), coalesce(jsonb_agg(x order by rn) filter (where rn <= 5), '[]') into v_n, v_items from (
        select row_number() over (order by m.theoretical_cogs - m.revenue_ex_gst * m.target_cogs_pct / 100 desc, m.item) rn,
               jsonb_build_object('what', left(m.item, 80),
                 'detail', 'Sells ~$' || to_char(round(m.revenue_ex_gst / m.units * 1.1, 2), 'FM99990.00')
                           || ', cost ' || round(m.cogs_pct)::text || '% vs ' || round(m.target_cogs_pct)::text || '% target. About $'
                           || round(m.theoretical_cogs - m.revenue_ex_gst * m.target_cogs_pct / 100)::text || ' short in 28 days ('
                           || round(m.units)::text || ' sold). '
                           || case when m.cogs_pct >= 2 * m.target_cogs_pct then 'Check the recipe cost first.'
                                   else 'On target at ~$' || to_char(ceil(m.theoretical_cogs / m.units / (m.target_cogs_pct / 100) * 1.1 * 10) / 10, 'FM99990.00') || '.' end) x
          from reporting.item_margin_28d m
         where m.department = 'Cafe' and m.over_target and m.units >= 5 and m.target_cogs_pct > 0) q;
      v_cafe := jsonb_build_object('state', case when v_n > 0 then 'attention' else 'ok' end, 'count', v_n, 'items', v_items);
    end if;
  exception when others then v_cafe := na; end;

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
    'automations', v_auto, 'unusual', v_unusual, 'costs', v_costs, 'cafe', v_cafe);
end $$;

revoke all on function public.owner_attention(timestamptz) from public, anon, authenticated;
grant execute on function public.owner_attention(timestamptz) to service_role;
