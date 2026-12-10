-- Background jobs health + weekly log clear-out (10 Dec 2026, Josh: "Go ahead with all" to the Supabase improvements).
-- Why: scheduled jobs that call a server function (Xero bridge, new-product sweep) show "succeeded" in cron even when
-- the call itself is refused, and pg_net keeps call results for only ~6 hours. Nothing told Josh.
-- 1) background_call_failures: a copy of every refused/failed pg_net call (status >= 300, or no answer), captured every
--    30 min by bg_failures_capture() before pg_net drops them.
-- 2) jobs_health(): failed calls + failed cron runs in the last 24 h, for the Josh tab "Background jobs" button
--    (delivery-app GET /owner/jobs-health). service_role only.
-- 3) purge_old_logs(): weekly, deletes log rows older than 90 days: cron.job_run_details, square_poll_log,
--    pipeline_health_log, xero_api_log GET rows only (Xero writes are kept as the audit trail), and
--    background_call_failures older than 30 days.
-- New objects only; nothing existing changes. Rollback: db/rollback/20261220_jobs_health_rollback.sql
do $guard$ begin
  if to_regclass('public.background_call_failures') is not null then
    raise exception 'jobs_health refused: already applied';
  end if;
end $guard$;

create table public.background_call_failures (
  response_id  bigint primary key,           -- net._http_response.id
  happened_at  timestamptz not null,
  status_code  integer,
  error_msg    text,
  what         text not null,                -- short label worked out from the answer
  detail       text,                         -- first 300 characters of the answer
  captured_at  timestamptz not null default now()
);
alter table public.background_call_failures enable row level security;
revoke all on public.background_call_failures from anon, authenticated;
create index background_call_failures_happened_idx on public.background_call_failures (happened_at desc);
comment on table public.background_call_failures is
  'Refused or failed server calls made by scheduled jobs (pg_net), copied every 30 min by bg_failures_capture(). Kept 30 days.';

create or replace function public.bg_failures_capture()
returns integer
language plpgsql
security definer
set search_path = ''
as $fn$
declare n integer;
begin
  insert into public.background_call_failures (response_id, happened_at, status_code, error_msg, what, detail)
  select r.id, r.created, r.status_code, left(r.error_msg, 300),
         case
           when r.content like '%"swept"%' or r.content like '%receipt_id, sweep%' then 'New-product set-up'
           when r.content like '%AuthorizationUnsuccessful%' then 'Xero said not allowed'
           when r.content like '%QueryParseException%' then 'Xero query not understood'
           when r.content like '%"error":"unauthorised"%' then 'Key check refused the call'
           when r.status_code is null then 'No answer (timed out or network)'
           else 'Server call failed'
         end,
         left(coalesce(r.content, r.error_msg), 300)
    from net._http_response r
   where (r.status_code is null or r.status_code >= 300 or r.error_msg is not null)
  on conflict (response_id) do nothing;
  get diagnostics n = row_count;
  return n;
end $fn$;

create or replace function public.jobs_health()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $fn$
declare calls jsonb; jobs jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object('at', f.happened_at, 'what', f.what, 'status', f.status_code, 'detail', left(f.detail, 160))
                            order by f.happened_at desc), '[]'::jsonb)
    into calls
    from (select * from public.background_call_failures
           where happened_at > now() - interval '24 hours' order by happened_at desc limit 30) f;
  select coalesce(jsonb_agg(jsonb_build_object('at', d.start_time, 'what', coalesce(j.jobname, 'job ' || d.jobid), 'detail', left(d.return_message, 160))
                            order by d.start_time desc), '[]'::jsonb)
    into jobs
    from (select * from cron.job_run_details
           where start_time > now() - interval '24 hours' and status = 'failed' order by start_time desc limit 30) d
    left join cron.job j on j.jobid = d.jobid;
  return jsonb_build_object('ok', true, 'calls', calls, 'jobs', jobs,
                            'count', jsonb_array_length(calls) + jsonb_array_length(jobs), 'checked_at', now());
end $fn$;

create or replace function public.purge_old_logs()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $fn$
declare a int; b int; c int; d int; e int;
begin
  delete from cron.job_run_details where end_time < now() - interval '90 days'; get diagnostics a = row_count;
  delete from public.square_poll_log where ran_at < now() - interval '90 days'; get diagnostics b = row_count;
  delete from public.pipeline_health_log where captured_at < now() - interval '90 days'; get diagnostics c = row_count;
  delete from public.xero_api_log where called_at < now() - interval '90 days' and method = 'GET'; get diagnostics d = row_count;
  delete from public.background_call_failures where happened_at < now() - interval '30 days'; get diagnostics e = row_count;
  return jsonb_build_object('cron_runs', a, 'square_poll', b, 'pipeline_health', c, 'xero_reads', d, 'call_failures', e);
end $fn$;

revoke all on function public.bg_failures_capture() from public, anon, authenticated;
revoke all on function public.jobs_health() from public, anon, authenticated;
revoke all on function public.purge_old_logs() from public, anon, authenticated;
grant execute on function public.jobs_health() to service_role;

select public.bg_failures_capture();   -- keep what pg_net still holds now
select cron.schedule('capture-call-failures', '7,37 * * * *', 'select public.bg_failures_capture();');
-- Sunday 3:30 am Melbourne daylight time (Saturday 16:30 UTC)
select cron.schedule('purge-old-logs', '30 16 * * 6', 'select public.purge_old_logs();');
