-- Rolls back 20270107_item_sales_v2: restores the 20270105 item_sales body (item_sales_fig keeps the 20270106 gross fix).
-- Run only after reverting the Edge build that reads the v2 keys (the v50 page ignores missing keys, so either order is safe).
begin;
create or replace function public.item_sales(p_stock_item_id bigint, p_money boolean)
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
drop function if exists public.item_sales_vars(bigint);
drop function if exists public.item_sales_base_units(text[], numeric[], date, date);
revoke all on function public.item_sales(bigint, boolean) from public, anon, authenticated;
grant execute on function public.item_sales(bigint, boolean) to service_role;
commit;
