-- RECORD ONLY: applied directly to the live database as Supabase migration 20261209215844 (pin_search_path_on_helper_functions_20261209).
-- Copied verbatim from supabase_migrations.schema_migrations on 10 Dec 2026. Do not re-run.

alter function public.claim_reply(integer,jsonb) set search_path = public, pg_temp;
alter function public.delivery_is_box_unit(text) set search_path = public, pg_temp;
alter function public.delivery_is_test(text) set search_path = public, pg_temp;
alter function public.ingest_line_xero_nonstock(text,date,text) set search_path = public, pg_temp;
alter function public.is_fresh_produce_category(text) set search_path = public, pg_temp;
alter function public.norm_invoice_no(text) set search_path = public, pg_temp;
alter function public.norm_title(text) set search_path = public, pg_temp;
alter function public.price_op_key(bigint,integer) set search_path = public, pg_temp;
alter function public.shift_note_reply(integer,jsonb) set search_path = public, pg_temp;
alter function public.xero_doc_date(jsonb) set search_path = public, pg_temp;
