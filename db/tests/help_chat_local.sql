\set ON_ERROR_STOP 1
-- Local check of 20270102_help_chat (PG 16): cap, 14-day clean-up, escalation, report has no chat text, re-run refused.
create role anon; create role authenticated; create role service_role;
\i /home/user/poppies-receive/db/migrations/20270102_help_chat.sql
select public.help_claim('2026-12-15', 2) ->> 'ok' as a1, public.help_claim('2026-12-15', 2) ->> 'used' as a2, public.help_claim('2026-12-15', 2) ->> 'reason' as a3_cap;
select public.help_claim('2026-12-16', 2) ->> 'used' as next_day;
select public.help_log('{"chat_id":"6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b","question":"labels?","answer":"x","tools":["today_overview"],"offered_josh":true,"outcome":"answered","topic":"labels","input_tokens":10,"output_tokens":5,"cost_usd":0.0001}');
select public.help_log('{"chat_id":"11111111-4a59-4e6f-8a7b-9c0d1e2f3a4b","question":"q","outcome":"answered","topic":"stock"}');
insert into public.help_chats (chat_id, question, outcome, created_at) values ('22222222-4a59-4e6f-8a7b-9c0d1e2f3a4b','old','answered', now() - interval '20 days');
select public.help_log('{"chat_id":"33333333-4a59-4e6f-8a7b-9c0d1e2f3a4b","question":"q2","outcome":"refusal","topic":"other"}');
select count(*) as rows_after_cleanup from public.help_chats;
select public.help_report(14) as before_escalation;
select public.help_escalated('6f1d2c3b-4a59-4e6f-8a7b-9c0d1e2f3a4b') as esc;
select (public.help_report(14))->>'unresolved' as unresolved_after, (public.help_report(14))->>'escalated' as escalated_after;
select public.help_report(14)::text ~ 'labels\?' as report_leaks_question;
\i /home/user/poppies-receive/db/migrations/20270102_help_chat.sql
