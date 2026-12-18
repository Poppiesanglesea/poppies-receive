-- Live check of 20270113_app_error_log, ALWAYS rolled back (ends with an exception that carries the results).
-- Build: python3 db/tests/build_app_error_log_live_test.py > /tmp/ael_live.sql, then run the whole file as ONE
-- statement batch (Supabase SQL editor / execute_sql). Expect: ERROR "ROLLED BACK OK {...}". Nothing is kept.
create temp table ael_before on commit drop as select * from public.v_pipeline_health;
create temp table ael_t (k text primary key, v numeric) on commit drop;
do $$ declare t0 timestamptz := clock_timestamp(); j jsonb; begin
  j := public.engine_health(); insert into ael_t values ('eh_before_ms', extract(epoch from clock_timestamp() - t0) * 1000);
  insert into ael_t values ('eh_before_alert', (j->>'alert')::boolean::int), ('eh_before_reasons', jsonb_array_length(j->'reasons'));
end $$;
-- @@MIGRATION@@
do $$
declare t0 timestamptz; j jsonb; r record; out jsonb;
begin
  if exists (select * from public.v_pipeline_health where sort <> 22 except all select * from ael_before)
     or exists (select * from ael_before except all select * from public.v_pipeline_health where sort <> 22) then
    raise exception 'FAIL: checks 1-21 changed';
  end if;
  select * into r from public.v_pipeline_health where sort = 22;
  if r.status <> 'ok' or r.detail <> 'No staff app errors in 24h' then raise exception 'FAIL: empty check 22 %', row_to_json(r); end if;
  t0 := clock_timestamp(); j := public.engine_health();
  insert into ael_t values ('eh_after_ms', extract(epoch from clock_timestamp() - t0) * 1000), ('eh_after_reasons', jsonb_array_length(j->'reasons'));
  if jsonb_array_length(j->'reasons') <> (select v from ael_t where k = 'eh_before_reasons') then raise exception 'FAIL: engine_health reasons changed with no errors'; end if;
  -- a simulated alert: one error 5 times, alerts switched on (only inside this rolled-back transaction)
  perform public.log_app_error('server', '/receipts/:id/submit', 500, 'PGRST000: simulated', 'test');
  perform public.log_app_error('server', '/receipts/:id/submit', 500, 'PGRST000: simulated', 'test', 4);
  if (select count(*) from public.app_error_log) <> 1 or (select count from public.app_error_log) <> 5 then raise exception 'FAIL: upsert'; end if;
  select * into r from public.v_pipeline_health where sort = 22;
  if r.status <> 'warn' then raise exception 'FAIL: not capped at warn while off: %', row_to_json(r); end if;
  update public.app_config set value = 'on' where key = 'app_error_alerts';
  j := public.engine_health();
  if not (j->>'alert')::boolean or not exists (select 1 from jsonb_array_elements_text(j->'reasons') x where x like '%Staff app errors: 5 error(s) in 24h, worst: sending a delivery (5)%') then
    raise exception 'FAIL: alert not in engine_health reasons: %', j->'reasons';
  end if;
  if not exists (select 1 from jsonb_array_elements(public.owner_attention()->'automations'->'items') i where i->>'what' = 'Staff app errors') then
    raise exception 'FAIL: owner_attention';
  end if;
  if has_table_privilege('anon', 'public.app_error_log', 'select') or has_function_privilege('anon', 'public.log_app_error(text,text,integer,text,text,integer)', 'execute')
     or has_table_privilege('authenticated', 'public.app_error_log', 'select') or has_function_privilege('authenticated', 'public.log_app_error(text,text,integer,text,text,integer)', 'execute')
     or not has_function_privilege('service_role', 'public.log_app_error(text,text,integer,text,text,integer)', 'execute') then
    raise exception 'FAIL: privileges';
  end if;
end $$;
-- the rollback, run inside the same transaction, must restore both definitions byte for byte
-- @@ROLLBACK@@
do $$ declare out jsonb; begin
  if md5(pg_get_viewdef('public.v_pipeline_health'::regclass, true)) <> 'f0f8380cb0a402e3a88fa478517dae42' then raise exception 'FAIL: view not restored'; end if;
  if (select md5(pg_get_functiondef('public.owner_attention(timestamp with time zone)'::regprocedure))) <> 'bcac6c41471ebbed9fe8e2921abc40db' then raise exception 'FAIL: owner_attention not restored'; end if;
  if to_regclass('public.app_error_log') is not null then raise exception 'FAIL: table left after rollback'; end if;
  select jsonb_object_agg(k, round(v, 1)) into out from ael_t;
  raise exception 'ROLLED BACK OK %', out || jsonb_build_object('checks_1_21_identical', true, 'alert_reason', true, 'owner_attention', true, 'privileges', true, 'rollback_restores_exactly', true);
end $$;
