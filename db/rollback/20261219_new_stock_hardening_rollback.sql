-- Rollback for 20261219_new_stock_hardening: stops the cron, drops the sweep functions and key, restores new_stock_apply and shift_handover.
select cron.unschedule('new-stock-sweep') where exists (select 1 from cron.job where jobname = 'new-stock-sweep');
drop function if exists public.new_stock_sweep_request();
drop function if exists public.new_stock_sweep_key_ok(text);
delete from vault.secrets where name = 'new_stock_sweep_key';
do $r$ declare d text; begin
  for d in select definition from function_backup where label = 'pre-new-stock-hardening-2026-12-10'
             and fn_name in ('new_stock_apply', 'shift_handover') loop
    execute d;
  end loop;
  if not found then raise exception 'rollback refused: backup pre-new-stock-hardening-2026-12-10 not found'; end if;
end $r$;
