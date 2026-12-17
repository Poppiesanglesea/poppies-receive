-- Run only after reverting the Edge route (v50) that calls it.
drop function if exists public.item_sales(bigint, boolean);
drop function if exists public.item_sales_fig(text[], date, date, boolean);
