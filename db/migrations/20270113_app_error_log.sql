-- 20270113_app_error_log (18 Dec 2026, Claude). STAGED: not applied. Needs Josh's yes.
-- Staff app error log for the 5:30 pm watchdog. No new service, schedule, cron job or e-mail.
--   app_error_log     one row per distinct error per hour (fingerprint, hour_at), count adds up; kept 90 days
--                     (log_app_error deletes older rows as it goes, so no purge job).
--   app_error_clean   second clean of a message (links, query strings, keys, long numbers, e-mails, quoted values).
--   app_error_label   plain words for a route ("sending a delivery").
--   log_app_error     the only way in: service_role only. page/network: at most 50 new fingerprints an hour.
--   v_pipeline_health check 22 "Staff app errors" (last 24 h, network errors left out), appended to the LIVE view
--                     definition; checks 1-21 are untouched. engine_health() picks up alert rows with no change.
--                     Status: ok < 3 errors; warn 3+; alert = one error 5+ times or 15+ in all, but ONLY when
--                     app_config 'app_error_alerts' = 'on'. It starts 'off' (capped at warn) for the first 7 days;
--                     switch on only after reviewing the real counts and Josh's yes.
--   owner_attention() "Staff app errors" added to the automations list (exact one-place text change).
-- The previous view and owner_attention() are saved in function_backup (label pre-app-error-log-2026-12-18) and as
-- files in db/rollback/20270113_app_error_log_*. Rollback: db/rollback/20270113_app_error_log_rollback.sql.
-- Local test: db/tests/app_error_log_local.sql. Live test (always rolled back): db/tests/app_error_log_live_rollback_test.sql.
begin;

do $$ begin
  if to_regclass('public.app_error_log') is not null or to_regprocedure('public.log_app_error(text,text,integer,text,text,integer)') is not null then
    raise exception 'app_error_log refused: already applied';
  end if;
  if to_regclass('public.v_pipeline_health') is null or to_regprocedure('public.owner_attention(timestamp with time zone)') is null
     or to_regclass('public.function_backup') is null or to_regclass('public.app_config') is null then
    raise exception 'app_error_log refused: a source is missing';
  end if;
  if pg_get_viewdef('public.v_pipeline_health'::regclass, true) like '%Staff app errors%'
     or pg_get_viewdef('public.v_pipeline_health'::regclass, true) !~ '\s+ORDER BY 1;$' then
    raise exception 'app_error_log refused: v_pipeline_health is not in the expected shape';
  end if;
end $$;

-- ---- table ---------------------------------------------------------------------------------------------------------
create table public.app_error_log (
  id          bigserial primary key,
  hour_at     timestamptz not null,
  first_at    timestamptz not null default now(),
  last_at     timestamptz not null default now(),
  count       integer not null default 1 check (count > 0),
  source      text not null check (source in ('server', 'background', 'page', 'network')),
  route       text not null check (length(route) <= 120),
  status      integer,
  message     text not null check (length(message) <= 300),
  build       text check (length(build) <= 80),
  fingerprint text not null,
  unique (fingerprint, hour_at)
);
create index app_error_log_last_at on public.app_error_log (last_at);
alter table public.app_error_log enable row level security;   -- no policies: only service_role / the owner read it
revoke all on table public.app_error_log from public, anon, authenticated;
revoke all on sequence public.app_error_log_id_seq from public, anon, authenticated;
comment on table public.app_error_log is 'Staff app (delivery-app + iPad page) errors, one row per distinct error per hour, kept 90 days. Written only by log_app_error(). 20270113_app_error_log.';

-- ---- helpers -------------------------------------------------------------------------------------------------------
create function public.app_error_clean(p text) returns text
language sql immutable set search_path = pg_catalog as $f$
  select coalesce(nullif(left(btrim(replace(replace(regexp_replace(
    regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(
      regexp_replace(regexp_replace(regexp_replace(translate(left(coalesce(p, ''), 4000), chr(1) || chr(2), ''),
        '"([a-z_][a-z0-9_.]*)"', chr(1) || '\1' || chr(1), 'g'),
        '(^|[^[:alpha:]])''([a-z_$][[:alnum:]_$.]*)''', '\1' || chr(2) || '\2' || chr(2), 'g'),
        'https?://\S+', '<link>', 'gi'),
        '\?\S*=\S*', '', 'g'),
        '[[:alnum:]._%+-]+@[[:alnum:]-]+(\.[[:alnum:]-]+)+', '<email>', 'g'),
        '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}', ':id', 'g'),
        '\m(?=[[:alnum:]_-]*[0-9])(?=[[:alnum:]_-]*[[:alpha:]])[[:alnum:]_-]{20,}', '<key>', 'g'),
        '\+?[0-9][0-9 ()-]{6,}[0-9]', '<number>', 'g'),
        'Key \(([^)]*)\)=\([^)]*\)', 'Key (\1)=(…)', 'g'),
        '"[^"\x01]*"', '"…"', 'g'),
        '(^|[^[:alpha:]])''[^'']*''', '\1''…''', 'g'),
      '\s+', ' ', 'g'), chr(1), '"'), chr(2), '''')), 300), ''), '(no message)')
$f$;

create function public.app_error_label(p_source text, p_route text) returns text
language sql immutable set search_path = pg_catalog as $f$
  select case
    when p_source = 'background' then 'handing products to set-up'
    when p_source in ('page', 'network') then 'the iPad page' || coalesce(' (' || nullif(p_route, '/unknown') || ')', '')
    when p_route = '/today' then 'loading Today'
    when p_route like '/receipts/%/submit' then 'sending a delivery'
    when p_route like '/receipts%' then 'a new delivery'
    when p_route like '/deliveries%' or p_route like '/tasks/%' then 'deliveries to finish'
    when p_route like '/retail-lines%' then 'retail lines'
    when p_route like '/notes%' then 'shift notes'
    when p_route like '/calendar%' then 'the calendar'
    when p_route = '/shift' or p_route like '/shift/%' then 'this shift / labels'
    when p_route like '/claims%' then 'supplier claims'
    when p_route like '/order-%' or p_route = '/wastage' then 'Running low'
    when p_route like '/enquiries%' then 'customer enquiries'
    when p_route like '/garden/%' then 'Garden lookup'
    when p_route like '/prices%' then 'shelf prices'
    when p_route like '/recent%' then 'recent deliveries'
    when p_route like '/help%' then 'Help chat'
    when p_route like '/owner%' then 'the Josh tab'
    else coalesce(p_route, 'unknown') end
$f$;

-- ---- writer --------------------------------------------------------------------------------------------------------
create function public.log_app_error(p_source text, p_route text, p_status integer, p_message text, p_build text, p_count integer default 1)
returns text language plpgsql security definer set search_path = public, pg_temp as $f$
declare
  v_hour  timestamptz := date_trunc('hour', now());
  v_route text := left(coalesce(nullif(btrim(p_route), ''), '/unknown'), 120);
  v_msg   text := public.app_error_clean(p_message);
  v_n     integer := least(greatest(coalesce(p_count, 1), 1), 100);
  v_fp    text;
begin
  if p_source is null or p_source not in ('server', 'background', 'page', 'network') then return 'ignored'; end if;
  v_fp := md5(p_source || '|' || v_route || '|' || coalesce(p_status::text, '') || '|' || regexp_replace(v_msg, '[0-9]+', '#', 'g'));
  delete from public.app_error_log where last_at < now() - interval '90 days';   -- 90-day keep, no purge job
  if p_source in ('page', 'network') and not exists (select 1 from public.app_error_log where fingerprint = v_fp and hour_at = v_hour) then
    perform pg_advisory_xact_lock(hashtext('app_error_log_page_cap'));
    if (select count(*) from public.app_error_log where hour_at = v_hour and source in ('page', 'network')) >= 50
       and not exists (select 1 from public.app_error_log where fingerprint = v_fp and hour_at = v_hour) then
      return 'capped';
    end if;
  end if;
  insert into public.app_error_log as l (hour_at, count, source, route, status, message, build, fingerprint)
  values (v_hour, v_n, p_source, v_route, p_status, v_msg, left(p_build, 80), v_fp)
  on conflict (fingerprint, hour_at) do update
     set count = l.count + excluded.count, last_at = now(), build = coalesce(excluded.build, l.build);
  return 'logged';
end $f$;

revoke all on function public.app_error_clean(text) from public, anon, authenticated;
revoke all on function public.app_error_label(text, text) from public, anon, authenticated;
revoke all on function public.log_app_error(text, text, integer, text, text, integer) from public, anon, authenticated;
grant execute on function public.log_app_error(text, text, integer, text, text, integer) to service_role;

insert into public.app_config (key, value, note)
values ('app_error_alerts', 'off', 'Staff app errors health check: off = capped at warn (no watchdog e-mail). Set on only with Josh''s yes after the 7-day review (from 20270113_app_error_log).')
on conflict (key) do nothing;

-- ---- backups of what changes next ----------------------------------------------------------------------------------
insert into public.function_backup (label, fn_name, signature, definition, captured_at)
select 'pre-app-error-log-2026-12-18', 'v_pipeline_health', 'view', pg_get_viewdef('public.v_pipeline_health'::regclass, true), now()
union all
select 'pre-app-error-log-2026-12-18', 'owner_attention', 'owner_attention(timestamp with time zone)', pg_get_functiondef('public.owner_attention(timestamp with time zone)'::regprocedure), now();

create temp table app_error_log_pre_checks on commit drop as select sort, check_name from public.v_pipeline_health;

-- ---- check 22, appended to the live view ---------------------------------------------------------------------------
do $$
declare
  v_def text := pg_get_viewdef('public.v_pipeline_health'::regclass, true);
  v_new text;
  v_add constant text := $add$
UNION ALL
 SELECT 22 AS sort,
    'Staff app errors'::text AS check_name,
        CASE
            WHEN e.total = 0 THEN 'No staff app errors in 24h'::text
            ELSE ((((e.total || ' error(s) in 24h, worst: '::text) || e.worst_label) || ' ('::text) || e.worst_n) || ')'::text ||
                CASE WHEN e.raw = 'alert'::text AND NOT e.alerts_on THEN ' (alerts off until Josh switches them on)'::text ELSE ''::text END
        END AS detail,
        CASE
            WHEN e.raw = 'alert'::text AND e.alerts_on THEN 'alert'::text
            WHEN e.raw = 'ok'::text THEN 'ok'::text
            ELSE 'warn'::text
        END AS status,
    e.total::numeric AS metric
   FROM ( SELECT s.total, s.worst_n, s.worst_label,
                CASE WHEN s.worst_n >= 5 OR s.total >= 15 THEN 'alert'::text WHEN s.total >= 3 THEN 'warn'::text ELSE 'ok'::text END AS raw,
                COALESCE(( SELECT c.value = 'on'::text FROM app_config c WHERE c.key = 'app_error_alerts'::text), false) AS alerts_on
           FROM ( SELECT COALESCE(sum(f.n), 0::bigint) AS total,
                        COALESCE(max(f.n), 0::bigint) AS worst_n,
                        (array_agg(f.label ORDER BY f.n DESC, f.label))[1] AS worst_label
                   FROM ( SELECT app_error_label(l.source, l.route) AS label, l.fingerprint, sum(l.count) AS n
                           FROM app_error_log l
                          WHERE l.last_at > (now() - '24:00:00'::interval) AND l.source <> 'network'::text
                          GROUP BY (app_error_label(l.source, l.route)), l.fingerprint) f) s) e
  ORDER BY 1;$add$;
begin
  v_new := regexp_replace(v_def, '\s+ORDER BY 1;$', '') || v_add;
  execute 'create or replace view public.v_pipeline_health as ' || v_new;
end $$;

-- ---- owner_attention: one exact text change ------------------------------------------------------------------------
do $$
declare
  v_def text := pg_get_functiondef('public.owner_attention(timestamp with time zone)'::regprocedure);
  v_old constant text := $o$where check_name in ('Xero sync', 'Invoice reader queue', 'Weather job failures (since last success)') and status <> 'ok';$o$;
  v_rep constant text := $o$where check_name in ('Xero sync', 'Invoice reader queue', 'Weather job failures (since last success)', 'Staff app errors') and status <> 'ok';$o$;
begin
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 'app_error_log refused: owner_attention automations list not found exactly once';
  end if;
  execute replace(v_def, v_old, v_rep);
end $$;

do $$ begin
  if (select count(*) from public.v_pipeline_health where sort = 22) <> 1 then raise exception 'check 22 missing'; end if;
  if exists (select sort, check_name from public.v_pipeline_health where sort <> 22 except all select sort, check_name from app_error_log_pre_checks)
     or exists (select sort, check_name from app_error_log_pre_checks except all select sort, check_name from public.v_pipeline_health where sort <> 22) then
    raise exception 'app_error_log refused: checks 1-21 changed';
  end if;
  if has_table_privilege('anon', 'public.app_error_log', 'select') or has_function_privilege('anon', 'public.log_app_error(text,text,integer,text,text,integer)', 'execute')
     or has_function_privilege('authenticated', 'public.log_app_error(text,text,integer,text,text,integer)', 'execute') then
    raise exception 'app_error_log refused: anon/authenticated still have access';
  end if;
end $$;

commit;
