-- Roll back 20270102_help_chat.sql. Deletes Help's usage counts and the last 14 days of chats.
-- Deploy an Edge build without POST /help first (or leave it: it then answers "Help isn't ready yet").
select cron.unschedule(jobid) from cron.job where jobname = 'help-chats-purge';
drop function if exists public.help_purge();
drop function if exists public.help_report(integer);
drop function if exists public.help_escalated(uuid);
drop function if exists public.help_log(jsonb);
drop function if exists public.help_claim(date, integer);
drop table if exists public.help_chats;
drop table if exists public.help_usage;
