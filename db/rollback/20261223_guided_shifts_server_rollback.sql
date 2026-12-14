-- Rollback of 20261223_guided_shifts_server: restores shift_note_done and shift_note_json byte for byte from
-- function_backup ('pre-guided-shifts-server-2026-12-14'; also shift_note_remove), drops the new functions and the checks table.
-- Refuses if the migration was never applied. Recorded checks are lost (they only exist for the day they're made).
do $guard$ begin
  if to_regclass('public.shift_note_checks') is null then
    raise exception 'guided_shifts_server rollback refused: not applied';
  end if;
  if (select count(*) from function_backup where label = 'pre-guided-shifts-server-2026-12-14'
        and fn_name in ('shift_note_done', 'shift_note_json', 'shift_note_remove')) <> 3 then
    raise exception 'guided_shifts_server rollback refused: backups missing';
  end if;
end $guard$;
drop function public.shift_note_check(bigint, text, text, uuid, boolean, timestamptz);
drop function public.delivery_product_history(bigint, boolean, timestamptz);
drop function public.delivery_aged_jobs(integer, timestamptz);
drop function public.delivery_open_job_ages(timestamptz);
drop function public.delivery_job_age_days(timestamptz, timestamptz);
do $restore$ declare r record; begin
  for r in select definition from function_backup where label = 'pre-guided-shifts-server-2026-12-14'
             and fn_name in ('shift_note_json', 'shift_note_done', 'shift_note_remove', 'delivery_invoice_lines', 'delivery_recent_list') order by fn_name desc loop
    execute r.definition;
  end loop;
end $restore$;
drop function public.shift_note_is_question(shift_notes);
drop table public.shift_note_checks;
