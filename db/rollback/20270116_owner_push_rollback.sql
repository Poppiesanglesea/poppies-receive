-- Undo 20270116_owner_push (Josh's iPhone alerts). Staff tables and set-up are untouched.
begin;
select cron.unschedule(jobid) from cron.job where jobname in ('owner-push-send', 'owner-push-health');
drop trigger if exists owner_push_new_product on public.new_stock_lines;
drop trigger if exists owner_push_ask_josh on public.shift_notes;
drop function if exists public.owner_push_new_product();
drop function if exists public.owner_push_ask_josh();
drop function if exists public.owner_push_health(timestamptz);
drop function if exists public.owner_push_send_request();
drop function if exists public.owner_push_enqueue(text, text, text, text, text);
drop function if exists public.owner_push_send_key_ok(text);
drop function if exists public.owner_push_vapid(jsonb);
delete from vault.secrets where name in ('owner_push_send_key', 'owner_push_vapid');
drop table if exists public.owner_push_outbox;
drop table if exists public.owner_push_subscriptions;
delete from public.app_config where key in ('owner_push', 'owner_push_kinds');
commit;
-- Then delete Edge function owner-push (dashboard or CLI).
-- 20270117_owner_push_grants: its function goes too (grants go with the tables).
drop function if exists public.owner_push_set_kinds(text[]);
