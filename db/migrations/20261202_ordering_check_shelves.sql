-- ordering_check_shelves — a schedule can fold all its suggested lines under "Check shelves". 2 Dec 2026.
-- Why: for some suppliers (e.g. a daily produce run) Josh checks the shelves himself; the suggestions are a guide only.
-- What it does
--  * supplier_schedules.check_shelves boolean (nullable, no default; null/false = as before).
--  * order_due_today: appends column check_shelves (anchored, asserted patch of the 20261202_ordering_multi_schedule
--    definition; body otherwise unchanged). The page folds every line without a staff request under
--    "Check shelves — manual lines" when it is true. Staff requests stay on the card.
-- Grants: service_role only. Mutations on apply: one new empty column, one function definition, one function_backup row.
-- Rollback: db/rollback/20261202_ordering_check_shelves_rollback.sql
do $g$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'supplier_schedules'
              and column_name = 'check_shelves') then
    raise exception 'ordering_check_shelves refused: already applied';
  end if;
end $g$;

insert into public.function_backup (label, fn_name, signature, definition)
select 'pre-check-shelves-2026-12-02', p.proname, p.oid::regprocedure::text, pg_get_functiondef(p.oid)
  from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'order_due_today';

alter table public.supplier_schedules add column check_shelves boolean;

do $p$
declare v text; o1 text; n1 text; o2 text; n2 text;
begin
  v := pg_get_functiondef('public.order_due_today(date,timestamptz)'::regprocedure);
  o1 := 'lines jsonb, schedule_label text)';
  n1 := 'lines jsonb, schedule_label text, check_shelves boolean)';
  o2 := 'case when due.n_sched > 1 then coalesce(due.supplier_label, due.supplier_key) end';
  n2 := o2 || ', due.check_shelves';
  if (length(v) - length(replace(v, o1, ''))) / length(o1) <> 1 or (length(v) - length(replace(v, o2, ''))) / length(o2) <> 1 then
    raise exception 'ordering_check_shelves refused: order_due_today is not the expected definition';
  end if;
  drop function public.order_due_today(date, timestamptz);
  execute replace(replace(v, o1, n1), o2, n2);
  revoke all on function public.order_due_today(date, timestamptz) from public, anon, authenticated;
  grant execute on function public.order_due_today(date, timestamptz) to service_role;
end $p$;
