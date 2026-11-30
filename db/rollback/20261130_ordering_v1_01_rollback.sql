-- Rollback for ordering_v1_01 (30 Nov 2026). Run as ONE transaction.
-- Order: roll back the Edge function first (or accept that the ordering routes answer 500 until it is), then this.
-- Refuses (raises, nothing changed) when dropping the new supplier_schedules columns would lose data that someone
-- entered: any of the nine columns is non-null on any row. Clear or copy those values first (owner decision).
-- Staff requests, if any, are kept as evidence: order_requests / order_request_ops are renamed to *_archived (RLS on,
-- no anon/authenticated), not dropped. Restores delivery_app_selfcheck from function_backup label
-- 'pre-ordering-v1-2026-11-30'; refuses unless it is still exactly the post-migration definition recorded as
-- 'post-ordering-v1-2026-11-30'.
do $$
begin
  if to_regclass('public.order_requests') is null then
    raise exception 'ordering_v1_01 rollback refused: it is not applied (order_requests missing)';
  end if;
  if exists (select 1 from public.supplier_schedules
              where order_days is not null or cutoff_local is not null or delivery_days is not null or order_channel is not null
                 or order_target is not null or standing_order is not null or standing_order_note is not null
                 or departments is not null or schedule_confirmed_on is not null) then
    raise exception 'ordering_v1_01 rollback refused: supplier_schedules has ordering calendar values; clear or copy them first';
  end if;
  -- restore only while the live selfcheck is byte-for-byte the definition this migration left (any later edit, even one
  -- that keeps the order_ check, would otherwise be thrown away)
  if pg_get_functiondef('public.delivery_app_selfcheck()'::regprocedure) is distinct from
     (select definition from public.function_backup where label = 'post-ordering-v1-2026-11-30' and fn_name = 'delivery_app_selfcheck'
       order by id desc limit 1) then
    raise exception 'ordering_v1_01 rollback refused: delivery_app_selfcheck changed after this migration (or its post-migration record is missing); restore by hand';
  end if;
  if not exists (select 1 from public.function_backup where label = 'pre-ordering-v1-2026-11-30' and fn_name = 'delivery_app_selfcheck') then
    raise exception 'ordering_v1_01 rollback refused: backup pre-ordering-v1-2026-11-30 missing';
  end if;
end $$;

select fn_backup_restore('delivery_app_selfcheck', 'pre-ordering-v1-2026-11-30');
select cron.unschedule(jobid) from cron.job where jobname = 'order-sheet-snapshot';

drop function if exists public.order_schedule_upsert(text, jsonb);
drop function if exists public.order_schedule_list();
drop function if exists public.order_due_today(date, timestamptz);
drop function if exists public.order_sheet_refresh();
drop table if exists public.order_sheet_snapshot_meta;
drop table if exists public.order_sheet_snapshot;
drop function if exists public.order_request_set_status(bigint, text, uuid, text);
drop function if exists public.order_request_list_open(text);
drop function if exists public.order_request_add(jsonb, uuid, text);
drop function if exists public.order_request_replay(uuid, jsonb);
drop function if exists public.order_item_search(text);
drop function if exists public.order_request_json(bigint);
drop function if exists public.order_item_supplier(bigint);
drop function if exists public.order_supplier_name(text);
drop function if exists public.order_staff_ok(text);
drop function if exists public.order_weekday(date);
drop view if exists public.v_order_requests;

-- Empty tables are dropped. Otherwise they are archived; their indexes and identity sequence are renamed too, so a
-- later re-apply can create the tables again (a second archive needs the first one moved out of the way by hand).
do $$
begin
  if not exists (select 1 from public.order_requests) then
    drop table public.order_request_ops;
    drop table public.order_request_add_ops;
    drop table public.order_requests;
  else
    if to_regclass('public.order_requests_archived') is not null then
      raise exception 'ordering_v1_01 rollback refused: order_requests_archived already exists; move it first';
    end if;
    alter table public.order_request_ops rename to order_request_ops_archived;
    alter index public.order_request_ops_pkey rename to order_request_ops_archived_pkey;
    alter table public.order_request_add_ops rename to order_request_add_ops_archived;
    alter index public.order_request_add_ops_pkey rename to order_request_add_ops_archived_pkey;
    alter table public.order_requests rename to order_requests_archived;
    alter index public.order_requests_pkey rename to order_requests_archived_pkey;
    alter index public.order_requests_op_id_key rename to order_requests_archived_op_id_key;
    alter index public.order_requests_item_idx rename to order_requests_archived_item_idx;
    alter index public.order_requests_status_idx rename to order_requests_archived_status_idx;
    alter sequence public.order_requests_id_seq rename to order_requests_archived_id_seq;
    alter table public.order_requests_archived drop constraint if exists order_requests_stock_item_id_fkey;
    revoke all on public.order_requests_archived, public.order_request_ops_archived, public.order_request_add_ops_archived from public, anon, authenticated;
  end if;
end $$;

alter table public.supplier_schedules
  drop constraint if exists supplier_schedules_order_days_chk,
  drop constraint if exists supplier_schedules_delivery_days_chk,
  drop constraint if exists supplier_schedules_order_channel_chk,
  drop constraint if exists supplier_schedules_order_target_chk,
  drop constraint if exists supplier_schedules_standing_note_chk,
  drop constraint if exists supplier_schedules_departments_chk,
  drop column order_days, drop column cutoff_local, drop column delivery_days, drop column order_channel,
  drop column order_target, drop column standing_order, drop column standing_order_note, drop column departments,
  drop column schedule_confirmed_on;
