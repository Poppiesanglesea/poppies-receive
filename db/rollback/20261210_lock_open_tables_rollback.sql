-- Rollback for 20261210_lock_open_tables: RLS off again and the previous anon/authenticated grants
-- (TRUNCATE, TRIGGER, REFERENCES only) put back. Not recommended: it re-opens the advisor warning.
do $unlock$
declare t text;
begin
  foreach t in array array['produce_price_runs','packaged_price_runs','tmp_ff_images_20261130',
                           'supplier_photo_log','supplier_photo_sources','suppliers_backup_20261204'] loop
    if to_regclass('public.' || t) is not null then
      execute format('alter table public.%I disable row level security', t);
      execute format('grant truncate, trigger, references on table public.%I to anon, authenticated', t);
    end if;
  end loop;
end $unlock$;
