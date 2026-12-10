-- Find tab produce prices stay fresh (10 Dec 2026, Josh's yes to "All three (A, B and C)").
-- Why: Find shows a saved copy (delivery_price_cache). The Edge returns the old copy when it is >10 min old and only
-- refreshes in the background, and nothing refreshed it on a timer, so the first open each time showed prices from the
-- previous visit (often hours old). Also, produce set up through New stock is saved as category 'Fruit'/'Vegetables'
-- (Square's category name), which the list ignored.
-- A) cron 'find-price-cache-refresh': refresh the copy every 10 min, 7 am to 9 pm Melbourne daylight time (same UTC
--    hours as refresh_square_prices_daytime; one hour earlier in winter). Two Square reads per run.
-- B) delivery_price_list: count Grocer stock items in category Produce, Fruit or Vegetables (exact text replacement,
--    refused unless the live body is the md5 it was written against). Old body backed up as 'pre-find-prices-2026-12-10'.
-- No Edge change. Page change (re-fetch when stale) ships in index.html.
do $guard$ begin
  if exists (select 1 from cron.job where jobname = 'find-price-cache-refresh') then
    raise exception 'find_prices_fresh refused: already applied';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.delivery_price_list()'))
     is distinct from '6dbb5b516d0d25dab58b5bb7aaa08322' then
    raise exception 'find_prices_fresh refused: delivery_price_list is not the version this was written against';
  end if;
end $guard$;

insert into function_backup (label, fn_name, signature, definition)
select 'pre-find-prices-2026-12-10', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p where p.oid = 'public.delivery_price_list()'::regprocedure;

do $do$
declare d text; old_txt text; new_txt text;
begin
  d := pg_get_functiondef('public.delivery_price_list()'::regprocedure);
  old_txt := $o$s.category = 'Produce'$o$;
  new_txt := $n$s.category in ('Produce', 'Fruit', 'Vegetables')  -- find-prices 2026-12-10$n$;
  if (length(d) - length(replace(d, old_txt, ''))) / length(old_txt) <> 1 then
    raise exception 'find_prices_fresh refused: delivery_price_list text not found exactly once';
  end if;
  execute replace(d, old_txt, new_txt);
end $do$;

select cron.schedule('find-price-cache-refresh', '*/10 20-23,0-10 * * *', 'select public.delivery_price_cache_refresh();');
