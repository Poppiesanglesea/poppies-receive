-- RECORD ONLY: applied directly to the live database as Supabase migration 20261209215656 (small_fixes_revoke_and_order_sheet_hours).
-- Copied verbatim from supabase_migrations.schema_migrations on 10 Dec 2026. Do not re-run.

revoke execute on function public.produce_letter_category(text) from public, anon, authenticated;
select cron.alter_job((select jobid from cron.job where jobname = 'order-sheet-snapshot'), schedule := '*/20 0-10,18-23 * * *');
