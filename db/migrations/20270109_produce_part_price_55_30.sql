-- RECORD ONLY. Applied live 17 Dec 2026 ~9:03 pm Melbourne as Supabase migration 20261217210337 "produce_part_price_55_30"
-- by another session (not from this repo). Copied here 17 Dec so the repo matches the database. Do NOT re-run:
-- its guarded replace raises 'price_propose changed' once applied.
-- 17 Dec 2026 (Josh): halves sell at 55% of the whole's shelf price, quarters at 30%, both rounded up to 5c.
-- price_propose now passes the NEW whole price (v_new), so a custom whole price re-derives its half/quarter too.
create or replace function public.part_price_from_whole(p_whole numeric, p_share numeric)
 returns numeric language sql immutable set search_path to 'public'
as $f$
  select case when p_whole > 0 and p_share = 0.5 then ceil(round(p_whole * 0.55, 4) * 20) / 20
              when p_whole > 0 and p_share = 0.25 then ceil(round(p_whole * 0.30, 4) * 20) / 20 end
$f$;
revoke all on function public.part_price_from_whole(numeric, numeric) from public, anon, authenticated;
grant execute on function public.part_price_from_whole(numeric, numeric) to service_role;

drop function public.sync_part_variation_prices(bigint, boolean);
create function public.sync_part_variation_prices(p_stock_item_id bigint, p_dry_run boolean default false, p_whole_price numeric default null)
 returns jsonb language plpgsql set search_path to 'public', 'extensions', 'pg_temp'
as $function$
-- Half/quarter (part-of-whole) produce variations share the parent's stock item, so the rules
-- engine (one Square variation per stock item) never sees them. 17 Dec 2026 (Josh): Produce halves are 55% and
-- quarters 30% of the whole's price (p_whole_price = the new whole price, else the current shelf price), up to 5c.
-- Any other shared variation keeps the earlier cost-based rule.
declare r record; v_cents int; v_push jsonb; v_rows jsonb := '[]'::jsonb;
begin
  for r in
    select sm.square_variation_id, sm.square_variation_name, sm.retail_units_base, pv.price as old_price,
           case when ssm.retail_category = 'Produce' and sh.share in (0.5, 0.25)
                  then part_price_from_whole(coalesce(p_whole_price, s.retail_sell_price), sh.share)
                when ssm.retail_category = 'Produce' then retail_price_for_pack(c.pack_cost, c.pack_grams, sm.retail_units_base, ssm.retail_category, ssm.taxable)
                else retail_price_for(round(c.pack_cost / nullif(c.pack_grams,0) * sm.retail_units_base, 4),
                            ssm.retail_category, ssm.taxable) end as new_price
      from square_sales_map sm
      join square_sync_map ssm on ssm.stock_item_id = sm.retail_stock_item_id
      join stock_items s on s.id = sm.retail_stock_item_id
      join v_pricing_policy_for_item p on p.stock_item_id = ssm.stock_item_id
      left join square_sales_map mm on mm.square_variation_id = ssm.square_variation_id
      cross join lateral (select sm.retail_units_base / nullif(coalesce(mm.retail_units_base, 1), 0) as share) sh
      left join lateral (select pack_cost, pack_grams from supplier_prices sp
                     where sp.stock_item_id = sm.retail_stock_item_id and not coalesce(sp.needs_review,false)
                     order by effective_from desc, id desc limit 1) c on true
      left join retail_part_variation_price pv on pv.square_variation_id = sm.square_variation_id
     where sm.retail_stock_item_id = p_stock_item_id and sm.active
       and sm.square_variation_id <> ssm.square_variation_id
       and p.method = 'band' and p.lane <> 'never'
  loop
    continue when r.new_price is null or r.new_price = r.old_price;
    if p_dry_run then
      v_rows := v_rows || jsonb_build_object('variation',r.square_variation_id,'from',r.old_price,'to',r.new_price,'action','would_push');
      continue;
    end if;
    v_cents := round(r.new_price*100)::int;
    v_push := square_set_variation_price(r.square_variation_id, v_cents);
    if (v_push->>'ok')::boolean then
      insert into retail_part_variation_price(square_variation_id, stock_item_id, price, updated_at, last_push)
      values (r.square_variation_id, p_stock_item_id, r.new_price, now(), v_push)
      on conflict (square_variation_id) do update set price=excluded.price, updated_at=now(), last_push=excluded.last_push;
    end if;
    v_rows := v_rows || jsonb_build_object('variation',r.square_variation_id,'from',r.old_price,'to',r.new_price,
                                           'action', case when (v_push->>'ok')::boolean then 'pushed' else 'failed' end);
  end loop;
  return v_rows;
end $function$;
revoke all on function public.sync_part_variation_prices(bigint, boolean, numeric) from public, anon, authenticated;
grant execute on function public.sync_part_variation_prices(bigint, boolean, numeric) to service_role;

do $m$
declare d text; a text;
begin
  d := pg_get_functiondef('public.price_propose(jsonb)'::regprocedure);
  a := 'sync_part_variation_prices(v_item, true)';
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'price_propose changed'; end if;
  execute replace(d, a, 'sync_part_variation_prices(v_item, true, v_new)');

  d := pg_get_functiondef('public.new_stock_make_half(bigint)'::regprocedure);
  a := 'round((x->>''price'')::numeric / 2, 2)';
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'make_half price changed'; end if;
  d := replace(d, a, 'part_price_from_whole((x->>''price'')::numeric, 0.5)');
  a := '  update new_stock_lines set result = result || jsonb_build_object(''half'', jsonb_build_object(
           ''item_name''';
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'make_half tail changed'; end if;
  -- save the starting price so later price changes to the half are not blocked (only for a half created here, at this price)
  d := replace(d, a, '  if v_price is not null and v_note is null then
    insert into retail_part_variation_price (square_variation_id, stock_item_id, price, note)
    values (v_var_id, l.stock_item_id, v_price, ''new stock app half '' || current_date)
    on conflict (square_variation_id) do nothing;
  end if;
' || a);
  execute d;
end $m$;
