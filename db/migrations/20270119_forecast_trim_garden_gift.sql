-- 20270119_forecast_trim_garden_gift (21 Dec 2026, Claude; Josh's pick 7 of the data review). STAGED: not applied.
-- Garden and Gift Store forecasts miss by about 90-100% (reporting.forecast_accuracy, Oct-Dec), so keeping a daily
-- 14-day item forecast for them only fills the database. forecast_snapshot is the biggest table (111 MB); Garden and
-- Gift Store are about 3,300 of the ~17,800 rows it adds a day (Grocer 12,100, Cafe 2,400) and 86,212 rows in it now.
-- Change:
--   1. snapshot_forecast() stops saving item forecasts for stock items in the Garden or Gift Store departments.
--   2. Deletes the Garden and Gift Store rows already in forecast_snapshot (count checked first; refuses if far off).
-- Nothing else reads Garden/Gift item snapshots: v_forecast_accuracy just loses those items, engine_health only looks
-- at the newest snapshot date. The live item forecast (v_item_forecast) and the department sales forecast on the
-- Business Dashboard are not touched. Freed space is reused by new rows (the file does not shrink without VACUUM FULL).
-- Backs up snapshot_forecast as 'pre-forecast-trim-2026-12-21'. Rollback: db/rollback/20270119_forecast_trim_garden_gift_rollback.sql
-- (restores the function; the deleted snapshot rows only come back from a database backup).
insert into function_backup (label, fn_name, signature, definition)
select 'pre-forecast-trim-2026-12-21', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p where p.oid = 'public.snapshot_forecast()'::regprocedure
   and not exists (select 1 from function_backup b where b.label = 'pre-forecast-trim-2026-12-21');

do $do$
declare d text; old_txt text; new_txt text; n bigint;
begin
  d := pg_get_functiondef('public.snapshot_forecast()'::regprocedure);
  if position('forecast-trim' in d) > 0 then raise notice 'function already changed'; else
    old_txt := $o$     and f.cal_date <  v_today + 14
$o$;
    new_txt := $n$     and f.cal_date <  v_today + 14
     -- forecast-trim (21 Dec 2026): no item snapshots for Garden or Gift Store (forecasts miss by ~90-100%)
     and not exists (select 1 from stock_items si where si.id = f.stock_item_id and si.department in ('Garden', 'Gift Store'))
$n$;
    if (length(d) - length(replace(d, old_txt, ''))) / length(old_txt) <> 1 then
      raise exception 'snapshot_forecast has changed since this migration was written; not applied';
    end if;
    execute replace(d, old_txt, new_txt);
  end if;

  select count(*) into n from forecast_snapshot f join stock_items si on si.id = f.stock_item_id
   where si.department in ('Garden', 'Gift Store');
  -- 86,212 on 21 Dec 2026 and about 3,300 more a day until this runs; refuse if it looks nothing like that.
  if n > 400000 then raise exception 'forecast trim refused: % Garden/Gift Store rows is far more than expected', n; end if;
  delete from forecast_snapshot f using stock_items si
   where si.id = f.stock_item_id and si.department in ('Garden', 'Gift Store');
  raise notice 'forecast trim: deleted % Garden/Gift Store snapshot rows', n;
end $do$;
