-- Rollback of 20261219_find_prices_fresh.sql: removes the timed refresh and puts back delivery_price_list as it was
-- (from function_backup 'pre-find-prices-2026-12-10'). The saved price copy is left as it is.
do $rb$ declare d text; begin
  select definition into d from function_backup where label = 'pre-find-prices-2026-12-10' and fn_name = 'delivery_price_list'
   order by captured_at desc limit 1;
  if d is null then raise exception 'find_prices_fresh rollback: backup not found'; end if;
  execute d;
  perform cron.unschedule('find-price-cache-refresh') where exists (select 1 from cron.job where jobname = 'find-price-cache-refresh');
end $rb$;
