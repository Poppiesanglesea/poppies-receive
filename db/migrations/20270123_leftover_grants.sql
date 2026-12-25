-- 20270123_leftover_grants (22 Dec 2026, Claude; Josh: harden the app and Supabase). STAGED: not applied.
-- The public website keys (anon, authenticated) still hold TRUNCATE, TRIGGER, REFERENCES and MAINTAIN on about 280 public
-- tables and views. The web API can't use them, and the app only talks to Edge functions, so nothing changes for
-- anyone; this removes them, stops new tables getting them, and closes two trigger functions the advisor lists.
-- poppies_sites_report_v1 stays callable by anon: it checks its own token.
begin;
revoke truncate, trigger, references, maintain on all tables in schema public from anon, authenticated;
alter default privileges for role postgres in schema public revoke truncate, trigger, references, maintain on tables from anon, authenticated;
revoke execute on function public.owner_push_ask_josh(), public.owner_push_new_product() from public, anon, authenticated;
commit;
