-- Packaged price check v4 (29 Nov 2026). Fixes found on the first live run:
-- 1. Lard Ass butter: compared a Feel Good delivery ($47.85 / 6 = $7.98) with an older direct Lard Ass delivery ($7.20)
--    and suggested a shelf rise. Now the previous cost comes from the SAME supplier; if the item last came from a
--    different supplier, the job says so ("supplier_change") and suggests no price.
-- 2. Suggested price: the supplier RRP is used only when a supplier price list newer than the invoice has one
--    ("supplier_rrp"). Otherwise the shelf price is scaled by the cost change ("same_margin"), and any older RRP is
--    shown with its date so Josh can see how stale it is (stale lists set the chews at $2.95).
-- 3. Box sizes written "200g x 6 (Carton)" are read (delivery_retail_printed_pack misses them).
-- 4. Re-checking an invoice refreshes its open jobs and closes ones that no longer apply.
-- Adds new functions only (packaged_price_candidates_v2, packaged_printed_pack); nothing is dropped.

-- keep the version being replaced (rollback: rollback/20261129_packaged_price_v4_rollback.sql)
insert into function_backup (label, fn_name, signature, definition)
select 'pre-packaged-v4-2026-11-29', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p where p.oid = 'public.packaged_price_for_invoice(text, boolean)'::regprocedure
   and not exists (select 1 from function_backup b where b.label = 'pre-packaged-v4-2026-11-29');

create or replace function packaged_printed_pack(p text)
returns integer language sql immutable set search_path to 'public' as $$
  select coalesce(delivery_retail_printed_pack(p),
                  nullif((regexp_match(p, '\d\s*(?:g|kg|ml|l|lt|ltr)\s*[x×]\s*(\d{1,3})\M', 'i'))[1]::int, 0),
                  nullif((regexp_match(p, '[x×]\s*(\d{1,3})\s*\(?\s*(?:carton|ctn|case|box|pk|pack|tray)', 'i'))[1]::int, 0))
$$;

create or replace function packaged_price_candidates_v2(p_source_id text)
returns table(stock_item_id bigint, name text, square_variation_id text, supplier text, invoice_number text, invoice_date date,
              old_unit numeric, new_unit numeric, cost_pct numeric, shelf numeric, suggested numeric, suggest_basis text,
              cogs_pct_now numeric, cogs_pct_suggested numeric, booked_qty numeric, invoice_units numeric, issue text,
              prev_supplier text, prev_date date, rrp numeric, rrp_date date)
language sql stable set search_path to 'public' as $$
  with booked_all as (
    select substr(l.source, 9) source_id, l.stock_item_id, sum(l.qty_base) q
      from stock_ledger l where l.movement_type = 'delivery' and l.source like 'invoice:%' group by 1, 2),
  cur as (
    select il.stock_item_id, canonical_supplier(il.supplier) supplier, il.invoice_number, il.invoice_date,
           sum(il.qty * il.unit_price_ex_gst) / nullif(sum(il.qty), 0) p,
           max(coalesce(packaged_printed_pack(il.description), 1)) pk,
           count(distinct coalesce(packaged_printed_pack(il.description), 1)) n_packs,
           count(distinct il.unit_price_ex_gst) n_prices,
           sum(il.qty) qty, min(il.id) first_id, max(il.sku) sku
      from invoice_lines il
      join square_sync_map m on m.stock_item_id = il.stock_item_id and coalesce(m.sync_price, false) = false
     where il.source_id = p_source_id and il.booked and lower(il.kind) = 'invoice'
       and il.qty > 0 and il.unit_price_ex_gst > 0 and canonical_department(il.department) = 'Grocer'
     group by 1, 2, 3, 4),
  cur2 as (
    select c.*, b.q booked_q,
           case when c.pk > 1 then c.pk when b.q > c.qty then round(b.q / c.qty) else 1 end eff_pk
      from cur c left join booked_all b on b.source_id = p_source_id and b.stock_item_id = c.stock_item_id),
  prev as (  -- same supplier first; otherwise the latest from anyone, flagged as a supplier change
    select c.stock_item_id, x.unit_price_ex_gst pp, x.sup prev_supplier, x.invoice_date prev_date,
           case when coalesce(packaged_printed_pack(x.description), 1) > 1 then packaged_printed_pack(x.description)
                when pb.q > x.qty then round(pb.q / x.qty) else 1 end ppk
      from cur2 c
      cross join lateral (select y.*, canonical_supplier(y.supplier) sup from invoice_lines y
                           where y.stock_item_id = c.stock_item_id and y.booked and lower(y.kind) = 'invoice'
                             and y.qty > 0 and y.unit_price_ex_gst > 0 and y.source_id <> p_source_id
                             and (y.invoice_date, y.id) < (c.invoice_date, c.first_id)
                           order by (canonical_supplier(y.supplier) = c.supplier) desc, y.invoice_date desc, y.id desc limit 1) x
      left join booked_all pb on pb.source_id = x.source_id and pb.stock_item_id = x.stock_item_id),
  rrp as (   -- latest supplier-list RRP for this item from this supplier (by stock item or the invoice SKU)
    select c.stock_item_id, r.rrp_inc_gst rrp, r.captured_at::date rrp_date
      from cur2 c
      cross join lateral (select ci.rrp_inc_gst, ci.captured_at from supplier_catalogue_items ci
                           where ci.rrp_inc_gst > 0
                             and (ci.stock_item_id = c.stock_item_id
                                  or (c.sku is not null and ci.sku = c.sku
                                      -- supplier aliases are stored in mixed case, which canonical_supplier() misses
                                      and exists (select 1 from suppliers su where su.name = c.supplier
                                                   and (lower(ci.supplier_name) = lower(su.name)
                                                        or lower(ci.supplier_name) in (select lower(a) from unnest(su.aliases) a)))))
                           order by ci.captured_at desc limit 1) r),
  calc as (
    select c.*, si.name, si.retail_sell_price shelf, m.square_variation_id, coalesce(m.taxable, true) taxable, u.*,
           p.prev_supplier, p.prev_date, r.rrp, r.rrp_date,
           exists (select 1 from retail_price_history h where h.stock_item_id = c.stock_item_id
                    and h.changed_at > (c.invoice_date::timestamptz)) repriced
      from cur2 c
      join prev p on p.stock_item_id = c.stock_item_id
      join stock_items si on si.id = c.stock_item_id
      join lateral (select * from square_sync_map mm where mm.stock_item_id = c.stock_item_id limit 1) m on true
      left join rrp r on r.stock_item_id = c.stock_item_id
      cross join lateral packaged_unit_pair(c.p, c.eff_pk::int, p.pp, p.ppk::int,
                                            si.retail_sell_price / case when coalesce(m.taxable, true) then 1.1 else 1 end) u),
  judged as (
    select c.*, (new_unit - old_unit) / old_unit chg,
           new_unit / nullif(shelf / case when taxable then 1.1 else 1 end, 0) cogs_now,
           case when new_per_carton then qty * eff_pk else qty end inv_units,
           prev_supplier is distinct from supplier switched,
           rrp is not null and rrp_date >= invoice_date fresh_rrp
      from calc c where not repriced and shelf > 0),
  flagged as (
    select j.*,
           case
             when n_packs > 1 then 'box_size'
             when n_prices > 1 and (chg >= 0.03 or chg <= -0.10) then 'mixed_lines'
             when chg > 0.5 or chg < -0.33 or cogs_now > 1.2 then 'box_size'
             when switched and (chg >= 0.03 or chg <= -0.10) then 'supplier_change'
             when coalesce(booked_q, 0) <> inv_units and (chg >= 0.03 or chg <= -0.10) then 'price_and_stock'
             when coalesce(booked_q, 0) <> inv_units then 'stock'
             when chg >= 0.03 or chg <= -0.10 then 'price'
           end issue_
      from judged j),
  priced as (
    select f.*,
           case when issue_ in ('price', 'price_and_stock') then
                  case when fresh_rrp then round(rrp, 2) else ceil(shelf * (1 + chg) * 20) / 20 end end sug,
           case when issue_ in ('price', 'price_and_stock') then case when fresh_rrp then 'supplier_rrp' else 'same_margin' end end basis
      from flagged f where issue_ is not null)
  select stock_item_id, name, square_variation_id, supplier, invoice_number, invoice_date,
         round(old_unit, 4), round(new_unit, 4), round(chg * 100, 1), shelf, sug, basis,
         round(cogs_now * 100, 1),
         round(new_unit / nullif(sug / case when taxable then 1.1 else 1 end, 0) * 100, 1),
         booked_q, inv_units, issue_, prev_supplier, prev_date, rrp, rrp_date
    from priced
$$;

create or replace function packaged_price_for_invoice(p_source_id text, p_dry_run boolean default true)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare r record; n int := 0; v_closed int := 0; v_rows jsonb := '[]'; pi record; v_info jsonb; v_note text; v_items bigint[] := '{}';
        v_cost text; v_rrp text;
begin
  select * into pi from processed_invoices where source_id = p_source_id;
  for r in select * from packaged_price_candidates_v2(p_source_id) loop
    v_items := v_items || r.stock_item_id;
    v_cost := format('%s → %s (%s%%)', to_char(r.old_unit, 'FM990.00'), to_char(r.new_unit, 'FM990.00'), r.cost_pct);
    v_rrp := case when r.rrp is null then ''
                  when r.suggest_basis = 'supplier_rrp' then format(' Supplier RRP %s (price list %s).', to_char(r.rrp, 'FM990.00'), to_char(r.rrp_date, 'DD Mon'))
                  else format(' Last supplier RRP seen: %s on %s — may be out of date.', to_char(r.rrp, 'FM990.00'), to_char(r.rrp_date, 'DD Mon')) end;
    v_note := case r.issue
      when 'box_size' then format('Cost per item looks wrong (%s → %s). Check the box size on the invoice before pricing.', to_char(r.old_unit,'FM990.00'), to_char(r.new_unit,'FM990.00'))
      when 'mixed_lines' then format('Several prices for this item on one invoice (average %s, was %s). Check the lines are the same product.', to_char(r.new_unit,'FM990.00'), to_char(r.old_unit,'FM990.00'))
      when 'supplier_change' then format('Different supplier, not a price rise: %s now %s each; last from %s at %s (%s%%). Choose the supplier, or keep the price.',
                                         r.supplier, to_char(r.new_unit,'FM990.00'), r.prev_supplier, to_char(r.old_unit,'FM990.00'), r.cost_pct)
      when 'stock' then format('Invoice is %s items but %s were booked. Check the box size and stock.', r.invoice_units, coalesce(r.booked_qty,0))
      when 'price_and_stock' then format('Supplier cost %s.%s Invoice is %s items but %s were booked.', v_cost, v_rrp, r.invoice_units, coalesce(r.booked_qty,0))
      else format('Supplier cost %s.%s', v_cost, v_rrp) end
      || case when r.suggest_basis = 'same_margin' then ' Suggested price keeps the current margin.' else '' end;
    v_info := jsonb_strip_nulls(jsonb_build_object('origin', 'packaged', 'issue', r.issue, 'name', r.name, 'per', 'each',
      'stock_item_id', r.stock_item_id, 'square_variation_id', r.square_variation_id, 'old', r.shelf, 'new', r.suggested,
      'pct', case when r.suggested is not null then round((r.suggested - r.shelf) / r.shelf * 100, 2) end,
      'suggest_basis', r.suggest_basis, 'cost_old', r.old_unit, 'cost_new', r.new_unit, 'cost_pct', r.cost_pct,
      'cogs_now', r.cogs_pct_now, 'cogs_new', r.cogs_pct_suggested, 'booked_qty', r.booked_qty, 'invoice_units', r.invoice_units,
      'supplier', r.supplier, 'prev_supplier', r.prev_supplier, 'prev_date', r.prev_date, 'rrp', r.rrp, 'rrp_date', r.rrp_date, 'note', v_note));
    v_rows := v_rows || v_info;
    if not p_dry_run then
      update delivery_tasks set status = 'superseded', done_by = 'system', done_at = now()
       where kind = 'hold' and status = 'open' and stock_item_id = r.stock_item_id and info->>'origin' = 'packaged' and source_id <> p_source_id;
      insert into delivery_tasks (source_id, supplier, invoice_number, invoice_date, department, kind, stock_item_id, square_variation_id, info)
      values (p_source_id, canonical_supplier(coalesce(pi.supplier, r.supplier)), coalesce(pi.invoice_number, r.invoice_number),
              coalesce(pi.invoice_date, r.invoice_date), 'Grocer', 'hold', r.stock_item_id, r.square_variation_id, v_info)
      on conflict (source_id, kind, coalesce(stock_item_id, 0::bigint), coalesce(unmatched_id, 0::bigint))
      do update set info = excluded.info, square_variation_id = excluded.square_variation_id
       where delivery_tasks.status = 'open' and delivery_tasks.info->>'origin' = 'packaged';
      if found then n := n + 1; end if;
    end if;
  end loop;
  if not p_dry_run then
    -- jobs from an earlier run of this invoice that no longer apply
    update delivery_tasks set status = 'closed', done_by = 'system', done_at = now(),
           answer = coalesce(answer, '{}'::jsonb) || jsonb_build_object('closed_note', 'rechecked: no longer flagged')
     where source_id = p_source_id and kind = 'hold' and status = 'open' and info->>'origin' = 'packaged'
       and not (stock_item_id = any (v_items));
    get diagnostics v_closed = row_count;
    insert into packaged_price_runs (source_id, mode, result) values (p_source_id, 'live', jsonb_build_object('tasks', n, 'closed', v_closed, 'rows', v_rows))
    on conflict (source_id) do update set ran_at = now(), mode = 'live', result = excluded.result;
  end if;
  return jsonb_build_object('source_id', p_source_id, 'dry_run', p_dry_run, 'tasks_written', n, 'closed', v_closed, 'rows', v_rows);
end $$;

do $g$ declare f text; begin
  foreach f in array array['packaged_printed_pack(text)', 'packaged_price_candidates_v2(text)', 'packaged_price_for_invoice(text, boolean)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $g$;
