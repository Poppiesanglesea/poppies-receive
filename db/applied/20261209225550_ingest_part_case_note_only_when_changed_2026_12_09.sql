-- RECORD ONLY: applied directly to the live database as Supabase migration 20261209225550 (ingest_part_case_note_only_when_changed_2026_12_09).
-- Copied verbatim from supabase_migrations.schema_migrations on 10 Dec 2026. Do not re-run.

do $mig$
declare d text; n text;
begin
  d := pg_get_functiondef('public.ingest_invoice_line(text,text,numeric,date,numeric,text,text,text,text)'::regprocedure);
  n := replace(d, 'if v_whole <> 0 and (trunc(', 'if v_whole <> 0 and v_whole <> v_dq and (trunc(');
  if n = d then raise exception 'anchor not found'; end if;
  execute n;
end $mig$;
