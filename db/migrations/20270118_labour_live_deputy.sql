-- 20270118_labour_live_deputy (21 Dec 2026, Claude; Josh's pick 2 of the data review). STAGED: not applied.
-- The labour reports (dash_labour_daily, reporting.labour_daily_dept, weekly_business_live, attention_live, forecasts)
-- read labour_daily, which is only loaded once a week (last load 15 Dec, covering to 13 Dec). The nightly Deputy job
-- (sync_deputy_labour, 6:20 am) already fills labour_daily_api, and from 2 Nov to 13 Dec the two match exactly
-- (v_deputy_sync_compare: 0 differing rows, same hours and cost every week).
-- Change: at the end of each run, sync_deputy_labour also copies into labour_daily every day in its window whose
-- Deputy timesheets are ALL approved (none in progress; discarded and leave shifts ignored, as before). A day with
-- an unapproved timesheet is left alone, so a half-approved day never shows as a low labour day. A day with no
-- Deputy shifts at all is left alone too. The weekly load can carry on; it writes the same numbers.
-- Applied as an exact text replacement with a guard; backs up the current definition as 'pre-labour-live-deputy-2026-12-21'.
-- Rollback: db/rollback/20270118_labour_live_deputy_rollback.sql. Local test: db/tests/data_review_local.sh.
insert into function_backup (label, fn_name, signature, definition)
select 'pre-labour-live-deputy-2026-12-21', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p where p.oid = 'public.sync_deputy_labour(date,date)'::regprocedure
   and not exists (select 1 from function_backup b where b.label = 'pre-labour-live-deputy-2026-12-21');

do $do$
declare d text; old_txt text; new_txt text;
begin
  d := pg_get_functiondef('public.sync_deputy_labour(date,date)'::regprocedure);
  if position('labour-live-deputy' in d) > 0 then raise notice 'already applied'; return; end if;
  old_txt := $o$  get diagnostics v_daily = row_count;
$o$;
  new_txt := $n$  get diagnostics v_daily = row_count;

  -- labour-live-deputy (21 Dec 2026): copy fully approved days into labour_daily, which the labour reports read.
  delete from labour_daily l
   using (select s.cal_date from labour_shifts_api s
           where s.cal_date between v_from and v_to and not s.discarded and not s.is_leave
           group by s.cal_date having bool_and(s.time_approved and not s.is_in_progress)) r
   where l.cal_date = r.cal_date;
  insert into labour_daily (cal_date, area, hours, cost, updated_at)
  select a.cal_date, a.area, a.hours, a.cost, now()
    from labour_daily_api a
   where a.cal_date between v_from and v_to
     and a.cal_date in (select s.cal_date from labour_shifts_api s
                         where s.cal_date between v_from and v_to and not s.discarded and not s.is_leave
                         group by s.cal_date having bool_and(s.time_approved and not s.is_in_progress));
$n$;
  if (length(d) - length(replace(d, old_txt, ''))) / length(old_txt) <> 1 then
    raise exception 'sync_deputy_labour has changed since this migration was written; not applied';
  end if;
  execute replace(d, old_txt, new_txt);
end $do$;
