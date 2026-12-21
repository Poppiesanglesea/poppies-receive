-- Rollback of 20270123_leftover_grants: puts the unused grants back.
begin;
grant truncate, trigger, references, maintain on all tables in schema public to anon, authenticated;
alter default privileges for role postgres in schema public grant truncate, trigger, references, maintain on tables to anon, authenticated;
grant execute on function public.owner_push_ask_josh(), public.owner_push_new_product() to public;
commit;
