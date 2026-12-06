-- Rollback of 20261213_calendar_notes.sql. Puts back the 20261207 shift_notes_list byte for byte (Use soon notes show on
-- Today from the day they were added again) and drops the calendar functions. Empty calendar tables are dropped; tables
-- holding rows are kept as calendar_notes_archived / calendar_note_days_archived (still service_role only).
do $rb$
begin
  if to_regclass('public.calendar_notes') is null then raise exception 'calendar_notes rollback: not applied'; end if;
end $rb$;

drop function if exists public.calendar_note_stop(bigint, text, boolean, timestamptz);
drop function if exists public.calendar_note_mark(bigint, date, text, text, boolean, timestamptz);
drop function if exists public.calendar_note_add(uuid, text, text, text, text, text, smallint[], date, date, text, boolean, timestamptz);
drop function if exists public.calendar_range(date, date, timestamptz);
drop function if exists public.calendar_suppliers();
drop function if exists public.calendar_note_json(public.calendar_notes, date, date);
drop function if exists public.calendar_note_on(public.calendar_notes, date);
drop function if exists public.calendar_note_occurs(public.calendar_notes, date);

-- the 20261207 shift_notes_list, unchanged
-- (open notes, and notes done today)
create or replace function public.shift_notes_list(p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with d as (select shift_note_day(p_now) today),
  n as (select x.* from shift_notes x, d
         where (x.done_at is null and (shift_note_hide_from(x) is null or shift_note_hide_from(x) > d.today))
            or (x.done_at is not null and shift_note_day(x.done_at) = d.today))
  select jsonb_build_object('today', d.today, 'now', p_now,
    'open', coalesce((select jsonb_agg(shift_note_json(n::shift_notes, d.today)
              order by case n.kind when 'use_soon' then 0 when 'unfinished' then 1 else 2 end,
                       n.use_by nulls last,
                       case when n.kind = 'heads_up' then not n.pinned end,
                       case when n.kind = 'heads_up' then -extract(epoch from n.created_at) else extract(epoch from n.created_at) end,
                       n.id)
             from n where n.done_at is null), '[]'::jsonb),
    'done_today', coalesce((select jsonb_agg(shift_note_json(n::shift_notes, d.today) order by n.done_at desc, n.id)
             from n where n.done_at is not null), '[]'::jsonb))
  from d
$$;
do $g$ begin
  execute 'revoke all on function public.shift_notes_list(timestamptz) from public, anon, authenticated';
  execute 'grant execute on function public.shift_notes_list(timestamptz) to service_role';
end $g$;

do $rb$
begin
  if exists (select 1 from public.calendar_notes) or exists (select 1 from public.calendar_note_days) then
    alter table public.calendar_note_days rename to calendar_note_days_archived;
    alter table public.calendar_notes rename to calendar_notes_archived;
  else
    drop table public.calendar_note_days;
    drop table public.calendar_notes;
  end if;
end $rb$;
