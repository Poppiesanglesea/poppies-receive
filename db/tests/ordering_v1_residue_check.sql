-- Run after db/tests/ordering_v1_rollback_test.sql on live: every row should say true (nothing left behind).
select 'no order_requests table' as check, to_regclass('public.order_requests') is null as ok
union all select 'no snapshot table', to_regclass('public.order_sheet_snapshot') is null
union all select 'no stub table', to_regclass('public.zzt_order_sheet_stub') is null
union all select 'no order_ functions', not exists (select 1 from pg_proc where pronamespace = 'public'::regnamespace and proname like 'order\_%')
union all select 'no new supplier_schedules columns', not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'supplier_schedules' and column_name in ('order_days', 'cutoff_local', 'schedule_confirmed_on'))
union all select 'no cron job', not exists (select 1 from cron.job where jobname = 'order-sheet-snapshot')
union all select 'no backup rows', not exists (select 1 from function_backup where label in ('pre-ordering-v1-2026-11-30', 'post-ordering-v1-2026-11-30'))
union all select 'no add-ops table', to_regclass('public.order_request_add_ops') is null
union all select 'no ZZT fixtures', not exists (select 1 from suppliers where name like 'ZZT %') and not exists (select 1 from stock_items where name like 'ZZT %')
union all select 'staff names unchanged', not exists (select 1 from app_config where key = 'delivery_staff_names' and value like '%ZZT%')
union all select 'order sheet is still the real view', pg_get_viewdef('public.v_supplier_order_sheet'::regclass) not like '%zzt_order_sheet_stub%'
union all select 'selfcheck has no order_ patch', position($x$order\_%$x$ in pg_get_functiondef('public.delivery_app_selfcheck()'::regprocedure)) = 0
union all select 'selfcheck ok', (delivery_app_selfcheck()->>'ok')::boolean;
