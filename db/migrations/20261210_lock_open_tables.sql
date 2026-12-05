-- lock_open_tables — turn on Row Level Security for the 6 public tables Supabase flagged as open. 5 Dec 2026.
-- Josh, 5 Dec: "fix supabase".
-- What it changes: RLS ON (no policies) for produce_price_runs, packaged_price_runs, tmp_ff_images_20261130,
--   supplier_photo_log, supplier_photo_sources, suppliers_backup_20261204; and revokes the leftover
--   TRUNCATE/TRIGGER/REFERENCES grants from anon and authenticated (RLS does not stop TRUNCATE).
-- Why it is safe (checked live 5 Dec): anon/authenticated never had SELECT/INSERT/UPDATE/DELETE on these tables;
--   every reader/writer is a SECURITY DEFINER function owned by postgres (produce/packaged price sweeps and
--   lookups, delivery_tasks_list, photo sweeps), the view v_tiles_needing_photo (owner postgres, not
--   security_invoker), or cron as postgres. postgres and service_role both have BYPASSRLS, so nothing they do changes.
--   No app, Edge or script code reads these tables through the REST API.
-- Mutations: RLS flag + grants only. No rows, functions or views change.
-- Rollback: db/rollback/20261210_lock_open_tables_rollback.sql

do $lock$
declare t text;
begin
  foreach t in array array['produce_price_runs','packaged_price_runs','tmp_ff_images_20261130',
                           'supplier_photo_log','supplier_photo_sources','suppliers_backup_20261204'] loop
    if to_regclass('public.' || t) is not null then
      execute format('alter table public.%I enable row level security', t);
      execute format('revoke all on table public.%I from anon, authenticated', t);
    end if;
  end loop;
end $lock$;
