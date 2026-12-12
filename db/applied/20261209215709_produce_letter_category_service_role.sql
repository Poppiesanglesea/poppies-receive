-- RECORD ONLY: applied directly to the live database as Supabase migration 20261209215709 (produce_letter_category_service_role).
-- Copied verbatim from supabase_migrations.schema_migrations on 10 Dec 2026. Do not re-run.

grant execute on function public.produce_letter_category(text) to service_role;
