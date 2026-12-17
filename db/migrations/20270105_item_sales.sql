-- Item sales for one product (17 Dec 2026, Claude). Edge delivery-app v50: GET /owner/item-sales/:stock_item_id.
-- Josh's ask: units and money figures for one product on his iPhone (owner devices only).
-- Read only. Source: square_order_lines + square_orders (COMPLETED orders, polled from Square every 30 minutes), joined to
-- the product's active Square variations through square_sales_map.retail_stock_item_id.
-- Money (p_money = true, owner only): gross = total_cents + discount_cents (see 20270106 fix; GST inclusive), discounts = discount_cents,
-- net = total_cents (= gross - discounts, GST inclusive), gst = tax_cents. All in cents.
-- Refunds are NOT deducted: the source table holds sales lines only (the response says refunds_included = false).
-- p_money = false gives units only, for the staff Help look-up Josh approved for after the 29 Dec pilot review.
-- With p_money = false no money key is built at all, so nothing can leak if a caller forgets to strip it.
-- Windows are Melbourne days and include today so far: last_7 = today and the 6 days before; last_28 likewise;
-- weeks = 8 Monday-to-Sunday weeks, oldest first, the current one partial; by_size = last 28 days per Square variation
-- (only when the product has more than one).
-- Roll back: db/rollback/20270105_item_sales_rollback.sql.

do $guard$ begin
  if to_regprocedure('public.item_sales(bigint,boolean)') is not null
     or to_regprocedure('public.item_sales_fig(text[],date,date,boolean)') is not null then
    raise exception 'item_sales refused: already applied';
  end if;
  if to_regclass('public.square_order_lines') is null or to_regclass('public.square_orders') is null
     or to_regclass('public.square_sales_map') is null or to_regclass('public.stock_items') is null then
    raise exception 'item_sales refused: a source table is missing';
  end if;
end $guard$;

-- Figures for a set of variations over [p_from, p_to] Melbourne days.
create function public.item_sales_fig(p_vars text[], p_from date, p_to date, p_money boolean)
returns jsonb language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  select case when p_money then
           jsonb_build_object('from', p_from, 'to', p_to, 'units', coalesce(sum(l.qty), 0), 'orders', count(distinct l.square_order_id),
             'gross_cents', coalesce(sum(l.gross_sales_cents), 0), 'discount_cents', coalesce(sum(l.discount_cents), 0),
             'net_cents', coalesce(sum(l.total_cents), 0), 'gst_cents', coalesce(sum(l.tax_cents), 0))
         else jsonb_build_object('from', p_from, 'to', p_to, 'units', coalesce(sum(l.qty), 0)) end
    from public.square_order_lines l join public.square_orders o using (square_order_id)
   where l.catalog_object_id = any (p_vars) and o.state = 'COMPLETED'
     and o.created_at >= (p_from::timestamp at time zone 'Australia/Melbourne')
     and o.created_at <  ((p_to + 1)::timestamp at time zone 'Australia/Melbourne')
$$;

create function public.item_sales(p_stock_item_id bigint, p_money boolean)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, pg_temp as $$
declare
  v_today date := (now() at time zone 'Australia/Melbourne')::date;
  v_week0 date := date_trunc('week', (now() at time zone 'Australia/Melbourne'))::date - 49;  -- Monday 7 weeks before this one
  v_name text; v_vars text[];
begin
  if p_stock_item_id is null or p_money is null then return jsonb_build_object('ok', false, 'reason', 'invalid'); end if;
  select s.name into v_name from public.stock_items s where s.id = p_stock_item_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  select array_agg(m.square_variation_id order by m.square_variation_id) into v_vars
    from public.square_sales_map m
   where m.retail_stock_item_id = p_stock_item_id and m.active and m.square_variation_id is not null;
  if v_vars is null then
    return jsonb_build_object('ok', true, 'stock_item_id', p_stock_item_id, 'name', v_name, 'linked', false, 'money', p_money);
  end if;

  return jsonb_build_object(
    'ok', true, 'stock_item_id', p_stock_item_id, 'name', v_name, 'linked', true, 'money', p_money,
    'today', v_today, 'variations', cardinality(v_vars), 'refunds_included', false,
    'data_to', (select max(o.fetched_at) from public.square_orders o),
    'last_7',  public.item_sales_fig(v_vars, v_today - 6,  v_today, p_money),
    'last_28', public.item_sales_fig(v_vars, v_today - 27, v_today, p_money),
    'weeks', (select jsonb_agg(public.item_sales_fig(v_vars, w, least(w + 6, v_today), p_money) order by w)
                from generate_series(0, 7) i, lateral (select v_week0 + 7 * i as w) x),
    'by_size', case when cardinality(v_vars) > 1 then
                 (select jsonb_agg(public.item_sales_fig(array[m.square_variation_id], v_today - 27, v_today, p_money)
                          || jsonb_build_object('size', coalesce(nullif(m.square_variation_name, ''), m.square_item_name, 'Size'))
                          order by m.square_variation_name)
                    from public.square_sales_map m where m.square_variation_id = any (v_vars))
               else '[]'::jsonb end);
end $$;

revoke all on function public.item_sales_fig(text[], date, date, boolean), public.item_sales(bigint, boolean)
  from public, anon, authenticated;
grant execute on function public.item_sales(bigint, boolean) to service_role;
