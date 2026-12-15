-- Staff Help chat (15 Dec 2026, Claude). Edge delivery-app v49 POST /help.
-- Two tables, both private (RLS on, no policies, no grants to anon/authenticated); only the Edge function's
-- service role calls the two functions below.
--   help_usage  one row per Melbourne day: how many Help questions were asked. help_claim() adds one atomically and
--               refuses past the day's cap, so a shared iPad key can't run up an unbounded bill.
--   help_chats  one row per question: screen, question, answer, which look-ups ran, tokens and estimated US$ cost.
--               Kept 14 days, then deleted by a daily pg_cron job (help-chats-purge, 03:17 UTC) even when nobody
--               uses Help; help_log() also deletes older rows each time it writes. help_usage rows older than 60 days
--               go with them. The migration refuses to run without pg_cron, so raw chat text can't outlive 14 days.
--   help_escalated() marks a chat escalated once the page's Ask Josh form has saved a question that started in Help.
--   help_report() gives Josh aggregated counts only (topics, outcomes, offered vs confirmed escalations, unresolved
--               chats, estimated cost, questions per day). It never returns question or answer text.
-- Nothing here touches stock, prices, orders, notes or Square. Safe to apply before or after the Edge deploy:
-- before it, nothing calls these; after the Edge deploy without this migration, Help answers "isn't ready yet".
-- Roll back: db/rollback/20270102_help_chat_rollback.sql.

do $guard$ begin
  if to_regclass('public.help_usage') is not null or to_regclass('public.help_chats') is not null then
    raise exception 'help_chat refused: already applied';
  end if;
  if to_regclass('cron.job') is null or to_regprocedure('cron.schedule(text,text,text)') is null then
    raise exception 'help_chat refused: pg_cron is needed for the 14-day clean-up';
  end if;
  if exists (select 1 from cron.job where jobname = 'help-chats-purge') then
    raise exception 'help_chat refused: a cron job named help-chats-purge already exists';
  end if;
end $guard$;

create table public.help_usage (
  day date primary key,
  questions integer not null default 0 check (questions >= 0)
);

create table public.help_chats (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  chat_id uuid not null,
  screen text,
  question text not null,
  answer text,
  tools jsonb not null default '[]'::jsonb,
  offered_josh boolean not null default false,
  outcome text not null,
  topic text not null default 'other',
  escalated_at timestamptz,
  input_tokens integer,
  output_tokens integer,
  cache_read_tokens integer,
  cache_write_tokens integer,
  cost_usd numeric(10,6)
);
create index help_chats_created_at on public.help_chats (created_at);

alter table public.help_usage enable row level security;
alter table public.help_chats enable row level security;
revoke all on public.help_usage, public.help_chats from public, anon, authenticated;

-- Claim one question for today (Melbourne date passed in by the Edge function). {ok, used, cap}; ok=false at the cap.
create function public.help_claim(p_day date, p_cap integer)
returns jsonb language plpgsql security definer set search_path = pg_catalog, pg_temp as $$
declare n integer;
begin
  if p_day is null or p_cap is null or p_cap < 0 then
    return jsonb_build_object('ok', false, 'reason', 'invalid');
  end if;
  insert into public.help_usage (day, questions) values (p_day, 0) on conflict (day) do nothing;
  update public.help_usage set questions = questions + 1
   where day = p_day and questions < p_cap
  returning questions into n;
  if n is null then
    return jsonb_build_object('ok', false, 'reason', 'cap', 'cap', p_cap,
      'used', (select questions from public.help_usage where day = p_day));
  end if;
  return jsonb_build_object('ok', true, 'used', n, 'cap', p_cap);
end $$;

-- Record one answered (or failed) question; deletes chats older than 14 days.
create function public.help_log(p jsonb)
returns jsonb language plpgsql security definer set search_path = pg_catalog, pg_temp as $$
begin
  delete from public.help_chats where created_at < now() - interval '14 days';
  insert into public.help_chats (chat_id, screen, question, answer, tools, offered_josh, outcome, topic,
    input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, cost_usd)
  values ((p->>'chat_id')::uuid, left(p->>'screen', 60), left(coalesce(p->>'question', ''), 800), left(p->>'answer', 4000),
    coalesce(p->'tools', '[]'::jsonb), coalesce((p->>'offered_josh')::boolean, false), left(coalesce(p->>'outcome', 'unknown'), 40), left(coalesce(p->>'topic', 'other'), 20),
    (p->>'input_tokens')::integer, (p->>'output_tokens')::integer, (p->>'cache_read_tokens')::integer,
    (p->>'cache_write_tokens')::integer, (p->>'cost_usd')::numeric);
  return jsonb_build_object('ok', true);
end $$;

-- The page reports a saved Ask Josh question that came from Help. Marks every row of that chat (idempotent).
create function public.help_escalated(p_chat uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, pg_temp as $$
declare n integer;
begin
  update public.help_chats set escalated_at = coalesce(escalated_at, now()) where chat_id = p_chat;
  get diagnostics n = row_count;
  return jsonb_build_object('ok', true, 'marked', n);
end $$;

-- Owner report over the last p_days (1-14) Melbourne days. Counts only, never chat text.
-- unresolved = chats where Help offered Send to Josh, refused, or failed, and nobody then saved an Ask Josh question.
create function public.help_report(p_days integer)
returns jsonb language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  with w as (
    select * from public.help_chats
     where (created_at at time zone 'Australia/Melbourne')::date
           > (now() at time zone 'Australia/Melbourne')::date - least(greatest(coalesce(p_days, 14), 1), 14)
  ), c as (
    select chat_id, bool_or(offered_josh or outcome in ('refusal', 'model_error', 'no_answer')) as needs_josh,
           bool_or(escalated_at is not null) as escalated
      from w group by chat_id
  )
  select jsonb_build_object(
    'questions', (select count(*) from w),
    'chats', (select count(*) from c),
    'cost_usd', (select coalesce(sum(cost_usd), 0) from w),
    'offered_josh', (select count(*) from c where needs_josh),
    'escalated', (select count(*) from c where escalated),
    'unresolved', (select count(*) from c where needs_josh and not escalated),
    'outcomes', coalesce((select jsonb_agg(jsonb_build_object('outcome', outcome, 'n', n) order by n desc)
                            from (select outcome, count(*) n from w group by outcome) o), '[]'::jsonb),
    'topics', coalesce((select jsonb_agg(jsonb_build_object('topic', topic, 'questions', q, 'offered_josh', o, 'escalated', e) order by q desc)
                          from (select topic, count(*) q, count(*) filter (where offered_josh) o,
                                       count(distinct chat_id) filter (where escalated_at is not null) e
                                  from w group by topic) t), '[]'::jsonb),
    'by_day', coalesce((select jsonb_agg(jsonb_build_object('day', d, 'questions', n) order by d)
                          from (select (created_at at time zone 'Australia/Melbourne')::date d, count(*) n from w group by 1) x), '[]'::jsonb));
$$;

-- Daily clean-up, independent of Help being used.
create function public.help_purge()
returns jsonb language plpgsql security definer set search_path = pg_catalog, pg_temp as $$
declare c integer; u integer;
begin
  delete from public.help_chats where created_at < now() - interval '14 days';
  get diagnostics c = row_count;
  delete from public.help_usage where day < (now() at time zone 'Australia/Melbourne')::date - 60;
  get diagnostics u = row_count;
  return jsonb_build_object('ok', true, 'chats_deleted', c, 'usage_deleted', u);
end $$;
select cron.schedule('help-chats-purge', '17 3 * * *', 'select public.help_purge()');

revoke all on function public.help_claim(date, integer), public.help_log(jsonb), public.help_escalated(uuid), public.help_report(integer),
  public.help_purge() from public, anon, authenticated;
grant execute on function public.help_claim(date, integer), public.help_log(jsonb), public.help_escalated(uuid), public.help_report(integer)
  to service_role;
