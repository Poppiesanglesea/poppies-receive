-- Item sales gross fix (17 Dec 2026, Claude), applied during the v50 release before the route went live.
-- Checked live: Square's gross_sales_money on a discounted line already equals total_money (what was taken), so
-- gross before discounts = total_cents + discount_cents. Matches base_price x qty on 1,402 of 2,294 discounted lines
-- without modifiers; gross_sales_cents = total_cents on all 2,294. Net stays total_cents.
do $guard$ begin
  if to_regprocedure('public.item_sales_fig(text[],date,date,boolean)') is null then
    raise exception 'item_sales_gross_fix refused: 20270105_item_sales is not applied';
  end if;
end $guard$;

create or replace function public.item_sales_fig(p_vars text[], p_from date, p_to date, p_money boolean)
returns jsonb language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  select case when p_money then
           jsonb_build_object('from', p_from, 'to', p_to, 'units', coalesce(sum(l.qty), 0), 'orders', count(distinct l.square_order_id),
             'gross_cents', coalesce(sum(coalesce(l.total_cents, 0) + coalesce(l.discount_cents, 0)), 0),
             'discount_cents', coalesce(sum(l.discount_cents), 0),
             'net_cents', coalesce(sum(l.total_cents), 0), 'gst_cents', coalesce(sum(l.tax_cents), 0))
         else jsonb_build_object('from', p_from, 'to', p_to, 'units', coalesce(sum(l.qty), 0)) end
    from public.square_order_lines l join public.square_orders o using (square_order_id)
   where l.catalog_object_id = any (p_vars) and o.state = 'COMPLETED'
     and o.created_at >= (p_from::timestamp at time zone 'Australia/Melbourne')
     and o.created_at <  ((p_to + 1)::timestamp at time zone 'Australia/Melbourne')
$$;
revoke all on function public.item_sales_fig(text[], date, date, boolean) from public, anon, authenticated;
