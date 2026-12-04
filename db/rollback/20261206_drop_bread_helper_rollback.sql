-- Rollback of 20261206_drop_bread_helper.sql: recreates bread_order_helper exactly as 20261205_shift_claims_bread.sql
-- left it (including the 4 Dec future-dated invoice fix), service_role only. Read-only function; no data involved.
-- Redeploy delivery-app v27 afterwards if the owner route is wanted back.
do $guard$ begin
  if to_regprocedure('public.bread_order_helper(text,integer,date,integer)') is not null then
    raise exception 'drop_bread_helper rollback refused: bread_order_helper already exists';
  end if;
end $guard$;

create function public.bread_order_helper(p_supplier text, p_weekday int, p_today date, p_weeks int default 8) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with prm as (
    select p_supplier as sup, p_weekday as wd, p_today as today, greatest(2, least(coalesce(p_weeks, 8), 26)) as weeks,
           p_today + (((p_weekday - extract(isodow from p_today)::int + 6) % 7) + 1) as target
  ),
  inv as (   -- one row per invoice; the delivery date is the linked docket photo's date when there is one
    select l.source_id, min(l.invoice_date) as invoice_date, min(l.invoice_number) as invoice_number
      from invoice_lines l, prm where l.supplier = prm.sup and l.invoice_date is not null group by l.source_id
  ),
  dated as (
    select i.*, v.d as verified_date, coalesce(v.d, i.invoice_date) as ddate
      from inv i left join lateral (
        select min((r.created_at at time zone 'Australia/Melbourne')::date) as d from delivery_receipts r
         where r.pdf_source_id = i.source_id and r.origin = 'photo' and not coalesce(r.is_fixture, false) and r.status <> 'cancelled') v on true
  ),
  hist as (   -- a future-dated invoice stays out even when an earlier docket photo gives its delivery date
    select d.* from dated d, prm where d.invoice_date <= prm.today and d.ddate <= prm.today and d.ddate > prm.today - prm.weeks * 7),
  sel as (select h.* from hist h, prm where extract(isodow from h.ddate) = prm.wd),
  lines as (
    select l.*, s.ddate,
           btrim(regexp_replace(regexp_replace(lower(coalesce(l.description, '')), '[-–]+', ' ', 'g'), '\s+', ' ', 'g')) as norm,
           case when coalesce(l.kind, 'invoice') <> 'invoice' or coalesce(l.qty, 0) <= 0 then 'not an invoice line'
                when l.description ~* '^\s*(delivery|freight|postage|courier|fuel)\M' or l.description ~* '\m(fee|surcharge)s?\M' then 'delivery or fee'
                when l.description ~* '\m(gingerbread|biscuits?|cookies?|brownies?|cakes?)\M' then 'not bread'
           end as excluded
      from invoice_lines l join sel s on s.source_id = l.source_id
  ),
  days as (select distinct ddate from sel),
  nd as (select count(*)::int as n from days),
  prods as (select norm from lines where excluded is null group by norm),
  grid as (   -- every product x every delivery day of this weekday; absent = 0
    select p.norm, d.ddate, coalesce((select sum(l.qty) from lines l where l.norm = p.norm and l.ddate = d.ddate and l.excluded is null), 0) as qty
      from prods p cross join days d
  ),
  stats as (
    select g.norm, count(*) filter (where g.qty > 0)::int as present,
           percentile_cont(0.5) within group (order by g.qty) as median, min(g.qty) as lo, max(g.qty) as hi,
           jsonb_agg(jsonb_build_object('date', g.ddate, 'qty', g.qty) order by g.ddate) as by_day
      from grid g group by g.norm
  ),
  names as (   -- most common invoiced spelling, and every spelling seen
    select norm, (array_agg(description order by n desc, description))[1] as name, jsonb_agg(description order by description) as variants
      from (select norm, description, count(*) n from lines where excluded is null group by 1, 2) z group by norm
  ),
  hols(m, d, name) as (values (12, 25, 'Christmas Day'), (12, 26, 'Boxing Day'), (1, 1, 'New Year''s Day'),
                              (1, 26, 'Australia Day'), (4, 25, 'Anzac Day')),
  near as (
    select h.name, make_date(y, h.m, h.d) as on_date
      from hols h, prm, generate_series(extract(year from prm.target)::int - 1, extract(year from prm.target)::int + 1) y
     where abs(make_date(y, h.m, h.d) - prm.target) <= 3
  )
  select jsonb_build_object(
    'supplier', prm.sup, 'weekday', prm.wd, 'today', prm.today, 'delivery_date', prm.target, 'weeks', prm.weeks,
    'schedule', (select jsonb_build_object('delivery_days', s.delivery_days, 'standing_order', s.standing_order,
                   'standing_order_note', s.standing_order_note) from supplier_schedules s
                  where s.supplier_key = lower(prm.sup) or s.supplier_label = prm.sup limit 1),
    'weekdays', coalesce((select jsonb_object_agg(w, n) from (select extract(isodow from ddate)::int w, count(*) n from hist group by 1) z), '{}'::jsonb),
    'future_ignored', (select count(*) from dated d where d.invoice_date > prm.today or d.ddate > prm.today),
    'deliveries', coalesce((select jsonb_agg(jsonb_build_object('date', s.ddate, 'invoice_date', s.invoice_date,
                     'invoice_number', s.invoice_number, 'basis', case when s.verified_date is not null then 'verified' else 'invoice_date' end)
                     order by s.ddate, s.source_id) from sel s), '[]'::jsonb),
    'verified', (select count(*) from sel where verified_date is not null),
    'proxy', (select count(*) from sel where verified_date is null),
    'products', coalesce((select jsonb_agg(jsonb_build_object('key', st.norm, 'name', nm.name, 'variants', nm.variants,
                     'present', st.present, 'deliveries', nd.n, 'median', st.median, 'min', st.lo, 'max', st.hi,
                     'suggested', round(st.median::numeric)::int, 'by_day', st.by_day,
                     'flags', to_jsonb(array_remove(array[
                        case when nd.n < 4 then 'few_deliveries' end,
                        case when st.present * 2 < nd.n then 'occasional' end,
                        case when st.hi - st.lo > greatest(1, st.median * 0.5) then 'varies' end,
                        case when jsonb_array_length(nm.variants) > 1 then 'name_variants' end], null)))
                     order by st.present desc, nm.name) from stats st join names nm using (norm), nd), '[]'::jsonb),
    'excluded', coalesce((select jsonb_agg(jsonb_build_object('description', x.description, 'reason', x.excluded, 'lines', x.n) order by x.excluded, x.description)
                     from (select description, excluded, count(*) n from lines where excluded is not null group by 1, 2) x), '[]'::jsonb),
    'holidays', coalesce((select jsonb_agg(jsonb_build_object('name', n.name, 'date', n.on_date) order by n.on_date) from near n), '[]'::jsonb))
    from prm
$$;

revoke all on function public.bread_order_helper(text,integer,date,integer) from public, anon, authenticated;
grant execute on function public.bread_order_helper(text,integer,date,integer) to service_role;
