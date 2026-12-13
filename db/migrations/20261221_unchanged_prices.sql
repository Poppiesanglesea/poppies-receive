-- Deliveries to finish: show booked produce whose price did not change (14 Dec 2026, Josh: "make those prices come up
-- in the deliveries to finish tab for the respective delivery so that the staff know they have been booked, just
-- without the tag change prompt").
-- Why: a delivery's screen listed only tag changes, counts and holds. Produce booked at an unchanged price (e.g.
-- Biodynamic 1037239's Valencia oranges) never appeared, so staff couldn't tell it had been booked.
-- What: delivery_unchanged_lines(source_id) lists the delivery's booked Grocer produce (category Produce, Fruit or
-- Vegetables, same as the Find price list) with its active, live Square price variation(s) and current register
-- price, leaving out any item that has a tag, hold or no-price job on this delivery. delivery_tasks_list adds it to
-- each card as 'unchanged'. Read-only: nothing changes Square, stock, prices or jobs. No Edge change (the Edge passes
-- the cards through).
do $guard$ begin
  if to_regprocedure('public.delivery_unchanged_lines(text)') is not null then
    raise exception 'unchanged_prices refused: already applied';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.delivery_tasks_list()'))
     is distinct from 'ac34475cfa82ddc60d64af8dd43e3d5c' then
    raise exception 'unchanged_prices refused: delivery_tasks_list is not the version this was written against';
  end if;
end $guard$;

insert into function_backup (label, fn_name, signature, definition)
select 'pre-unchanged-prices-2026-12-14', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p where p.oid = 'public.delivery_tasks_list()'::regprocedure;

create function public.delivery_unchanged_lines(p_source_id text)
returns jsonb
language sql stable security definer
set search_path to 'public'
as $f$
  select coalesce(jsonb_agg(x order by x->>'name'), '[]'::jsonb)
    from (select distinct on (m.square_variation_id)
                 produce_price_label(s.id, m.square_variation_id)
                 || jsonb_build_object('stock_item_id', s.id, 'price', round(vi.price, 2)) as x
            from stock_ledger l
            join stock_items s on s.id = l.stock_item_id
            join square_sales_map m on m.retail_stock_item_id = s.id and m.active and m.price_source
            join square_variation_identity vi on vi.variation_id = m.square_variation_id
                                             and vi.live and not coalesce(vi.is_archived, false) and vi.price is not null
           where l.source = 'invoice:' || p_source_id and l.movement_type = 'delivery'
             and canonical_department(s.department) = 'Grocer'
             and s.category in ('Produce', 'Fruit', 'Vegetables')
             and not exists (select 1 from delivery_tasks t
                              where t.source_id = p_source_id and t.stock_item_id = s.id
                                and t.kind in ('tag', 'hold', 'noprice'))
           order by m.square_variation_id) z
$f$;
revoke all on function public.delivery_unchanged_lines(text) from public, anon, authenticated;
grant execute on function public.delivery_unchanged_lines(text) to service_role;

do $do$
declare d text; old_txt text; new_txt text;
begin
  d := pg_get_functiondef('public.delivery_tasks_list()'::regprocedure);
  old_txt := $o$'boxes', delivery_box_lines(s.source_id)) c$o$;
  new_txt := $n$'boxes', delivery_box_lines(s.source_id),
                     'unchanged', delivery_unchanged_lines(s.source_id)) c$n$;
  if (length(d) - length(replace(d, old_txt, ''))) / length(old_txt) <> 1 then
    raise exception 'unchanged_prices refused: delivery_tasks_list text not found exactly once';
  end if;
  execute replace(d, old_txt, new_txt);
end $do$;
