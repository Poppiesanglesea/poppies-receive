-- Item sales v2 (17 Dec 2026, Claude). Edge delivery-app v51 keeps GET /owner/item-sales/:stock_item_id, owner key only.
-- Codex handover / Josh "get claude to build these improvements" (17 Dec), part 2:
--  * Coverage: data_to used to be max(square_orders.fetched_at) and the page called it "Today included up to …" even
--    when it was yesterday. Now covered_to = the last successful, complete, non-dry Square poll (square_poll_log), with
--    coverage = ok | stale (older than 75 minutes) | unknown (no such poll), and today_included = covered_to is today
--    (Melbourne). data_from = the first Square order on record; weeks that end before it have units = null (no data,
--    never 0) and a week that starts before it is marked partial_history.
--  * Discontinued sizes: every Square variation ever linked to this product is counted (inactive links too), unless that
--    variation was ever linked to another product (then it is left out and counted in history.relinked_excluded).
--    No line is counted twice: each Square variation id is used once.
--  * Advisory figures (owner only, p_money = true): average weekly units over the last 28 complete days, the same for the
--    28 days before (change_pct only when both periods are fully covered and the earlier one sold something), and an
--    estimate block: days of stock left and a suggested order quantity. Each is given only when its inputs are reliable;
--    otherwise available = false and reasons lists why (codes below). Nothing here orders, changes stock or prices.
--      stock: public.staff_waste_target(id) (the existing strict gate: Grocer scan item, one Square link, recent good
--             poll and count-guard check, no open count job, ledger = Square). purchase_only/recipe items never qualify.
--      units: every counted variation has retail_units_base > 0 (sale qty x base = stock units).
--      supplier: exactly one supplier on booked invoice lines for this product in the last 120 days, with exactly one
--             supplier_schedules row that is confirmed (schedule_confirmed_on) and has delivery_days.
--    Reason codes: purchase_only, stock_unreliable, units_unknown, history_short, coverage_not_ok, no_recent_sales,
--    supplier_unknown, schedule_unconfirmed, manual_fresh, category_unknown, relinked_sizes, lead_time_unknown.
--  * Review fixes (Codex, 17 Dec): history is the product's own first sale (product_first_sale), not the store's first
--    order, for the average, the comparison and the estimate. Any size also linked to another product (relinked) means
--    this product's history is incomplete: no average, no comparison, no estimate. Fresh produce, meat, seafood, dairy,
--    milk, eggs and bakery (by category, or perishable_no_stock) never get an estimate, even as scan items with a
--    confirmed schedule; a missing category blocks too. A missing supplier lead time blocks the order (never assumed 1).
--  * Money keys and before-refund wording are unchanged (gross = total + discount, 20270106).
-- p_money = false (staff, later) still returns units only and no estimate.
-- Roll back: db/rollback/20270107_item_sales_v2_rollback.sql (restores the 20270105 + 20270106 definitions).

do $guard$ begin
  if to_regprocedure('public.item_sales(bigint,boolean)') is null
     or to_regprocedure('public.item_sales_fig(text[],date,date,boolean)') is null then
    raise exception 'item_sales_v2 refused: 20270105_item_sales is not applied';
  end if;
  if to_regprocedure('public.item_sales_vars(bigint)') is not null then
    raise exception 'item_sales_v2 refused: already applied';
  end if;
  if to_regclass('public.square_poll_log') is null or to_regclass('public.invoice_lines') is null
     or to_regclass('public.supplier_schedules') is null or to_regprocedure('public.staff_waste_target(bigint)') is null
     or to_regprocedure('public.order_supplier_name(text)') is null then
    raise exception 'item_sales_v2 refused: a source is missing';
  end if;
end $guard$;

-- Variations whose sales belong to this product: every link ever made to it, minus any variation also linked elsewhere.
create function public.item_sales_vars(p_stock_item_id bigint)
returns table (variation text, size text, active boolean, units_base numeric, relinked boolean)
language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  select m.square_variation_id,
         min(coalesce(nullif(m.square_variation_name, ''), m.square_item_name, 'Size')),
         bool_or(m.active), min(m.retail_units_base),
         exists (select 1 from public.square_sales_map o where o.square_variation_id = m.square_variation_id
                  and o.retail_stock_item_id is distinct from p_stock_item_id)
    from public.square_sales_map m
   where m.retail_stock_item_id = p_stock_item_id and m.square_variation_id is not null
   group by m.square_variation_id
$$;

-- Units sold in stock (base) units over [p_from, p_to] Melbourne days; null if any counted variation has no base.
create function public.item_sales_base_units(p_vars text[], p_bases numeric[], p_from date, p_to date)
returns numeric language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  select case when cardinality(p_bases) <> cardinality(p_vars) or exists (select 1 from unnest(p_bases) b where b is null or b <= 0)
              then null
              else coalesce(sum(l.qty * b.base), 0) end
    from unnest(p_vars, p_bases) b(var, base)
    left join public.square_order_lines l on l.catalog_object_id = b.var
    left join public.square_orders o on o.square_order_id = l.square_order_id and o.state = 'COMPLETED'
     and o.created_at >= (p_from::timestamp at time zone 'Australia/Melbourne')
     and o.created_at <  ((p_to + 1)::timestamp at time zone 'Australia/Melbourne')
   where l.square_order_id is null or o.square_order_id is not null
$$;

create or replace function public.item_sales(p_stock_item_id bigint, p_money boolean)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_now timestamptz := now();
  v_today date := (now() at time zone 'Australia/Melbourne')::date;
  v_week0 date := date_trunc('week', (now() at time zone 'Australia/Melbourne'))::date - 49;
  v_item record; v_vars text[]; v_bases numeric[]; v_live int; v_off int; v_relinked int;
  v_cov timestamptz; v_covstate text; v_from date; v_last record;
  v_cur numeric; v_prev numeric; v_curbase numeric;
  v_target jsonb; v_sup text[]; v_sched record; v_reasons text[] := '{}'; v_est jsonb; v_daily numeric;
  v_d1 date; v_d2 date; v_day date; v_pfrom date; v_hist_ok boolean; v_cmp_ok boolean;
  v_block constant text[] := array['stock_unreliable','units_unknown','history_short','coverage_not_ok','no_recent_sales',
                                   'relinked_sizes','manual_fresh','category_unknown'];
begin
  if p_stock_item_id is null or p_money is null then return jsonb_build_object('ok', false, 'reason', 'invalid'); end if;
  select s.name, s.inventory_mode, s.category, coalesce(s.perishable_no_stock, false) as pns into v_item
    from public.stock_items s where s.id = p_stock_item_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  select array_agg(v.variation order by v.variation) filter (where not v.relinked),
         array_agg(v.units_base order by v.variation) filter (where not v.relinked),
         count(*) filter (where not v.relinked and v.active), count(*) filter (where not v.relinked and not v.active),
         count(*) filter (where v.relinked)
    into v_vars, v_bases, v_live, v_off, v_relinked
    from public.item_sales_vars(p_stock_item_id) v;
  if v_vars is null then
    return jsonb_build_object('ok', true, 'stock_item_id', p_stock_item_id, 'name', v_item.name, 'linked', false, 'money', p_money,
      'history', jsonb_build_object('relinked_excluded', coalesce(v_relinked, 0)));
  end if;

  select p.ran_at into v_cov from public.square_poll_log p
   where p.status = 'ok' and not p.partial and not p.dry_run order by p.ran_at desc limit 1;
  v_covstate := case when v_cov is null then 'unknown' when v_cov < v_now - interval '75 minutes' then 'stale' else 'ok' end;
  select (min(o.created_at) at time zone 'Australia/Melbourne')::date into v_from from public.square_orders o;
  -- This product's own first completed sale (any counted size). Store-wide history alone can't say the product was selling.
  select (min(o.created_at) at time zone 'Australia/Melbourne')::date into v_pfrom
    from public.square_order_lines l join public.square_orders o on o.square_order_id = l.square_order_id and o.state = 'COMPLETED'
   where l.catalog_object_id = any (v_vars);
  v_hist_ok := v_from is not null and v_pfrom is not null and v_pfrom <= v_today - 28 and v_relinked = 0;
  v_cmp_ok  := v_hist_ok and v_pfrom <= v_today - 56;

  v_cur  := (public.item_sales_fig(v_vars, v_today - 28, v_today - 1, false)->>'units')::numeric;
  v_prev := (public.item_sales_fig(v_vars, v_today - 56, v_today - 29, false)->>'units')::numeric;

  if p_money then
    if v_item.inventory_mode is distinct from 'scan' then v_reasons := v_reasons || 'purchase_only'::text; end if;
    v_target := public.staff_waste_target(p_stock_item_id);
    if v_target is null or v_item.inventory_mode is distinct from 'scan' then v_reasons := v_reasons || 'stock_unreliable'::text; end if;
    v_curbase := public.item_sales_base_units(v_vars, v_bases, v_today - 28, v_today - 1);
    if v_curbase is null then v_reasons := v_reasons || 'units_unknown'::text; end if;
    if v_from is null or v_pfrom is null or v_pfrom > v_today - 28 then v_reasons := v_reasons || 'history_short'::text; end if;
    if v_relinked > 0 then v_reasons := v_reasons || 'relinked_sizes'::text; end if;
    if v_item.category is null or btrim(v_item.category) = '' then v_reasons := v_reasons || 'category_unknown'::text;
    elsif v_item.pns or v_item.category ~* '(produce|fruit|veg|meat|seafood|fish|poultry|dairy|milk|cheese|egg|bakery|bread|fresh)' then
      v_reasons := v_reasons || 'manual_fresh'::text;
    end if;
    if v_covstate <> 'ok' then v_reasons := v_reasons || 'coverage_not_ok'::text; end if;
    if coalesce(v_curbase, 0) <= 0 and v_curbase is not null then v_reasons := v_reasons || 'no_recent_sales'::text; end if;
    v_daily := case when v_curbase > 0 then v_curbase / 28 end;

    select array_agg(distinct public.order_supplier_name(il.supplier)) into v_sup
      from public.invoice_lines il
     where il.stock_item_id = p_stock_item_id and il.booked and il.invoice_date >= v_today - 120 and il.supplier is not null;
    if coalesce(cardinality(v_sup), 0) <> 1 then
      v_reasons := v_reasons || 'supplier_unknown'::text;
    else
      select count(*) over () n, sc.lead_days, sc.delivery_days, sc.schedule_confirmed_on into v_sched
        from public.supplier_schedules sc
       where public.order_supplier_name(coalesce(sc.supplier_label, sc.supplier_key)) = v_sup[1] limit 1;
      if v_sched is null or v_sched.n <> 1 or v_sched.schedule_confirmed_on is null or v_sched.delivery_days is null
         or cardinality(v_sched.delivery_days) = 0 then
        v_reasons := v_reasons || 'schedule_unconfirmed'::text;
      elsif v_sched.lead_days is null or v_sched.lead_days < 0 then
        v_reasons := v_reasons || 'lead_time_unknown'::text;   -- never assume a lead time
      else
        for i in 0..21 loop
          v_day := v_today + i;
          if i >= v_sched.lead_days and to_char(v_day, 'Dy') = any (v_sched.delivery_days) then
            if v_d1 is null then v_d1 := v_day; elsif v_d2 is null then v_d2 := v_day; end if;
          end if;
        end loop;
        if v_d2 is null then v_reasons := v_reasons || 'schedule_unconfirmed'::text; end if;
      end if;
    end if;

    v_est := jsonb_build_object(
      'advisory', true, 'reasons', to_jsonb(v_reasons),
      'unit', v_target->>'unit', 'on_hand', case when v_target is not null then (v_target->>'balance')::numeric end,
      'daily_units', case when not (v_reasons && v_block)
                          then round(v_daily, 3) end,
      'days_left_available', not (v_reasons && v_block),
      'days_left', case when not (v_reasons && v_block)
                        then floor(((v_target->>'balance')::numeric / v_daily) * 10) / 10 end,
      'supplier', case when cardinality(v_sup) = 1 then v_sup[1] end,
      'order_available', cardinality(v_reasons) = 0,
      'next_delivery', case when cardinality(v_reasons) = 0 then v_d1 end,
      'covers_to', case when cardinality(v_reasons) = 0 then v_d2 end,
      'suggested_qty', case when cardinality(v_reasons) = 0
                            then greatest(0, ceil(v_daily * (v_d2 - v_today) - (v_target->>'balance')::numeric)) end);
  end if;

  return (jsonb_build_object(
    'ok', true, 'stock_item_id', p_stock_item_id, 'name', v_item.name, 'linked', true, 'money', p_money,
    'today', v_today, 'variations', cardinality(v_vars), 'refunds_included', false,
    'data_to', v_cov, 'covered_to', v_cov, 'coverage', v_covstate,
    'today_included', v_cov is not null and (v_cov at time zone 'Australia/Melbourne')::date = v_today,
    'data_from', v_from,
    'history', jsonb_build_object('live_sizes', v_live, 'discontinued_included', v_off, 'relinked_excluded', v_relinked,
                 'incomplete', v_relinked > 0 or v_from is null or v_from > v_week0),
    'comparison_available', v_cmp_ok,
    'last_7',  public.item_sales_fig(v_vars, v_today - 6,  v_today, p_money)
                 || jsonb_build_object('partial_history', v_from is null or v_from > v_today - 6),
    'last_28', public.item_sales_fig(v_vars, v_today - 27, v_today, p_money)
                 || jsonb_build_object('partial_history', v_from is null or v_from > v_today - 27),
    'product_first_sale', v_pfrom,
    'avg_weekly_units', case when v_hist_ok then round(v_cur / 4, 2) end,
    'prev_avg_weekly_units', case when v_cmp_ok then round(v_prev / 4, 2) end,
    'change_pct', case when v_cmp_ok and v_prev > 0 then round((v_cur - v_prev) / v_prev * 100) end,
    'weeks', (select jsonb_agg(case when v_from is null or least(w + 6, v_today) < v_from
                                    then jsonb_build_object('from', w, 'to', least(w + 6, v_today), 'units', null, 'no_data', true)
                                    else public.item_sales_fig(v_vars, w, least(w + 6, v_today), p_money)
                                         || jsonb_build_object('partial_history', w < v_from) end order by w)
                from generate_series(0, 7) i, lateral (select v_week0 + 7 * i as w) x),
    'by_size', case when cardinality(v_vars) > 1 then
                 (select jsonb_agg(public.item_sales_fig(array[v.variation], v_today - 27, v_today, p_money)
                          || jsonb_build_object('size', v.size, 'discontinued', not v.active) order by not v.active, v.size)
                    from public.item_sales_vars(p_stock_item_id) v where not v.relinked)
               else '[]'::jsonb end,
    'estimate', v_est)) - case when p_money then '' else 'estimate' end;  -- staff: no estimate key at all
end $$;

revoke all on function public.item_sales_vars(bigint), public.item_sales_base_units(text[], numeric[], date, date),
  public.item_sales(bigint, boolean) from public, anon, authenticated;
grant execute on function public.item_sales(bigint, boolean) to service_role;
