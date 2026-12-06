-- Rollback of 20261215_calendar_shift_notes: calendar_range back to the 20261213 body, byte for byte.
do $guard$ begin
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.calendar_range(date,date,timestamptz)'))
       = '88b0ffa286798b89eb86185a8fc7c9b6' then
    raise exception 'rollback refused: calendar_range is already the 20261213 version';
  end if;
end $guard$;

create or replace function public.calendar_range(p_from date, p_to date, p_now timestamptz default now()) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare
  v_today date := shift_note_day(p_now);
begin
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 41 then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick up to 6 weeks.'));
  end if;
  if p_from < v_today - 40 or p_to > v_today + 400 then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'The calendar goes back 40 days and about a year ahead.'));
  end if;
  return shift_note_reply(200, jsonb_build_object('ok', true, 'today', v_today, 'from', p_from, 'to', p_to,
    'use_by', coalesce((select jsonb_agg(shift_note_json(x, v_today) order by x.use_by, x.id)
                 from shift_notes x where x.kind = 'use_soon' and x.use_by between p_from and p_to), '[]'::jsonb),
    'notes', coalesce((select jsonb_agg(calendar_note_json(n, g.d::date, v_today) order by g.d, n.kind, n.id)
                 from generate_series(p_from, p_to, interval '1 day') g(d)
                 join calendar_notes n on n.start_on <= g.d::date and (n.end_on is null or n.end_on >= g.d::date)
                where calendar_note_on(n, g.d::date)), '[]'::jsonb),
    -- weekday (Mon..Sun) -> suppliers that usually deliver then. One name per supplier (two schedules of one supplier
    -- show once); the schedule's own label when the supplier has one schedule.
    'deliveries', coalesce((select jsonb_object_agg(w.wd, w.names) from (
                 select wd, jsonb_agg(label order by label) names from (
                   select distinct dd.wd, case when count(*) over (partition by s.nm, dd.wd) > 1 then s.nm else s.lbl end label
                   from (select order_supplier_name(coalesce(sc.supplier_label, sc.supplier_key)) nm,
                                coalesce(nullif(btrim(sc.supplier_label), ''), sc.supplier_key) lbl, sc.delivery_days
                           from supplier_schedules sc where sc.delivery_days is not null) s
                   cross join lateral unnest(s.delivery_days) dd(wd)
                   where dd.wd in ('Mon','Tue','Wed','Thu','Fri','Sat','Sun')) z
                 group by wd) w), '{}'::jsonb),
    'suppliers', to_jsonb(calendar_suppliers())));
end $$;

revoke all on function public.calendar_range(date,date,timestamptz) from public, anon, authenticated;
grant execute on function public.calendar_range(date,date,timestamptz) to service_role;
