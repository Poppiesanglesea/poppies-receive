-- 20270116_owner_push — Josh's iPhone alerts (19 Dec 2026, Claude, Josh's ask in project chat).
-- Web Push to the home-screen app on Josh's phone, for three things only:
--   new_product : a new-product set-up line moved to needs_josh (waiting on his price/check)
--   ask_josh    : staff saved an "Ask Josh: " question (from Today, a product, or Help)
--   health      : the 6:05 am health check (nightly_close -> pipeline_health_log) logged a check at status 'alert'
-- The database only queues messages (owner_push_outbox). A 1-minute job calls Edge owner-push /send when something
-- is waiting; that function encrypts and sends to each phone Josh turned alerts on for. Nothing is sent to staff.
-- Switch: app_config.owner_push = 'on' | 'off' (off = nothing new is queued and the job never calls out).
-- Per alert: app_config.owner_push_kinds (comma list), set by Josh's on/off switches on the iPhone alerts screen.
-- Keys never leave Supabase: this migration makes the send key in Vault; owner-push makes its own VAPID key pair on
-- first use and keeps it in Vault (owner_push_vapid). Deploy Edge owner-push first.
-- Undo: db/rollback/20270116_owner_push_rollback.sql
begin;

create table if not exists public.owner_push_subscriptions (
  id bigint generated always as identity primary key,
  endpoint text not null unique,
  p256dh text not null,
  auth text not null,
  label text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_ok_at timestamptz,
  last_error text,
  disabled_at timestamptz
);

create table if not exists public.owner_push_outbox (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('new_product', 'ask_josh', 'health', 'test')),
  event_key text not null unique,
  title text not null,
  body text not null,
  url text,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  attempts int not null default 0,
  phones int not null default 0,
  last_error text
);
create index if not exists owner_push_outbox_unsent on public.owner_push_outbox (id) where sent_at is null;

-- locked like every other table: only the service role (Edge functions) reads or writes them
alter table public.owner_push_subscriptions enable row level security;
alter table public.owner_push_outbox enable row level security;
revoke all on public.owner_push_subscriptions, public.owner_push_outbox from anon, authenticated;

insert into public.app_config (key, value, note)
values ('owner_push', 'on', 'Josh''s iPhone alerts (owner-push). off = nothing new is queued or sent.')
on conflict (key) do nothing;
-- Josh's per-alert choices from the iPhone alerts screen (all three on to start).
insert into public.app_config (key, value, note)
values ('owner_push_kinds', 'new_product,ask_josh,health', 'Which iPhone alerts Josh wants (owner-push): any of new_product, ask_josh, health.')
on conflict (key) do nothing;

-- Queue one message. Same event_key while still unsent = refresh its text (a delivery's 2nd waiting line updates the
-- 1st alert instead of sending two). Returns the outbox id, or null when switched off / already sent.
create or replace function public.owner_push_enqueue(p_kind text, p_key text, p_title text, p_body text, p_url text default './')
returns bigint language plpgsql security definer set search_path to '' as $$
declare v_id bigint;
begin
  if p_kind <> 'test' and (coalesce((select value from public.app_config where key = 'owner_push'), 'off') <> 'on'
      or not p_kind = any(string_to_array(coalesce((select value from public.app_config where key = 'owner_push_kinds'), ''), ','))) then
    return null;   -- switched off, or Josh turned this kind off on his phone
  end if;
  insert into public.owner_push_outbox (kind, event_key, title, body, url)
  values (p_kind, p_key, left(p_title, 80), left(p_body, 240), p_url)
  on conflict (event_key) do update set title = excluded.title, body = excluded.body
    where public.owner_push_outbox.sent_at is null
  returning id into v_id;
  return v_id;
end $$;
revoke all on function public.owner_push_enqueue(text, text, text, text, text) from public, anon, authenticated;

-- 1. New product waiting on Josh. One alert per delivery per 10 minutes, naming the first item and how many more.
create or replace function public.owner_push_new_product() returns trigger
language plpgsql security definer set search_path to '' as $$
declare v_sup text; v_fix boolean; v_names text[]; v_body text;
begin
  if new.status is distinct from 'needs_josh' or (tg_op = 'UPDATE' and old.status is not distinct from 'needs_josh') then
    return new;
  end if;
  begin
    select r.supplier, coalesce(r.is_fixture, false) into v_sup, v_fix from public.delivery_receipts r where r.id = new.receipt_id;
    if coalesce(v_fix, false) then return new; end if;
    select array_agg(coalesce(nullif(l.input->>'description', ''), 'a new product') order by l.line_no)
      into v_names from public.new_stock_lines l where l.receipt_id = new.receipt_id and l.status = 'needs_josh';
    v_body := coalesce(v_sup || ': ', '') || coalesce(v_names[1], 'a new product')
           || case when coalesce(array_length(v_names, 1), 1) > 1 then format(' and %s more', array_length(v_names, 1) - 1) else '' end
           || '. Staff can''t sell it until you answer.';
    perform public.owner_push_enqueue('new_product',
      format('ns:%s:%s', new.receipt_id, floor(extract(epoch from now()) / 600)::bigint),
      case when coalesce(array_length(v_names, 1), 1) > 1 then 'New products waiting on your price' else 'New product waiting on your price' end,
      v_body, './');
  exception when others then
    raise warning 'owner_push_new_product: %', sqlerrm;   -- an alert must never stop a set-up
  end;
  return new;
end $$;
drop trigger if exists owner_push_new_product on public.new_stock_lines;
create trigger owner_push_new_product after insert or update of status on public.new_stock_lines
  for each row execute function public.owner_push_new_product();

-- 2. Ask Josh question from staff (Josh's own notes are not pushed back to him).
create or replace function public.owner_push_ask_josh() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if new.kind = 'unfinished' and coalesce(new.body, '') like 'Ask Josh: %' and coalesce(new.created_by, '') <> 'Josh'
     and new.removed_at is null then
    begin
      perform public.owner_push_enqueue('ask_josh', 'note:' || new.id,
        'Question from ' || coalesce(nullif(new.created_by, ''), 'staff'),
        substr(new.body, length('Ask Josh: ') + 1), './');
    exception when others then
      raise warning 'owner_push_ask_josh: %', sqlerrm;   -- an alert must never stop a note being saved
    end;
  end if;
  return new;
end $$;
drop trigger if exists owner_push_ask_josh on public.shift_notes;
create trigger owner_push_ask_josh after insert on public.shift_notes
  for each row execute function public.owner_push_ask_josh();

-- 3. Morning health check. Reads only what nightly_close (6:05 am) already logged: no extra run of the slow view.
-- The job runs at 19:15 and 20:15 UTC; only the run that lands at 6 am Melbourne acts (daylight saving either way).
create or replace function public.owner_push_health(p_now timestamptz default now()) returns bigint
language plpgsql security definer set search_path to '' as $$
declare v_day date := (p_now at time zone 'Australia/Melbourne')::date; v_at timestamptz; v_checks text[]; v_n int;
begin
  if extract(hour from p_now at time zone 'Australia/Melbourne') <> 6 then return null; end if;
  select max(captured_at) into v_at from public.pipeline_health_log where captured_at > p_now - interval '3 hours' and captured_at <= p_now;
  if v_at is null then
    return public.owner_push_enqueue('health', 'health:' || v_day, 'Morning app check didn''t run',
      'The 6 am health check has no results today. Ask Claude to look at nightly_close.', './');
  end if;
  select array_agg(check_name order by check_name), count(*) into v_checks, v_n
    from public.pipeline_health_log where captured_at = v_at and status = 'alert';
  if coalesce(v_n, 0) = 0 then return null; end if;
  return public.owner_push_enqueue('health', 'health:' || v_day,
    case when v_n = 1 then 'App check found a problem' else format('App check found %s problems', v_n) end,
    array_to_string(v_checks, ', ') || '. Ask Claude to look.', './');
end $$;
revoke all on function public.owner_push_health(timestamptz) from public, anon, authenticated;

-- Keys, all in Vault and readable only by the service role (Edge functions).
do $k$ begin
  if not exists (select 1 from vault.secrets where name = 'owner_push_send_key') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(24), 'hex'), 'owner_push_send_key', 'owner-push /send key (20270116_owner_push)');
  end if;
end $k$;

create or replace function public.owner_push_send_key_ok(p_key text) returns boolean
language plpgsql stable security definer set search_path to '' as $$
declare k text; r int := 0;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'owner_push_send_key';
  if k is null or p_key is null or length(p_key) <> length(k) then return false; end if;
  for i in 1..length(k) loop r := r | (ascii(substr(k, i, 1)) # ascii(substr(p_key, i, 1))); end loop;
  return r = 0;
end $$;
revoke all on function public.owner_push_send_key_ok(text) from public, anon, authenticated;

-- VAPID key pair as {"public": ..., "private": ...}. The first call stores the pair it is given; every later call
-- (including a second function instance racing it) gets the stored pair back, so there is only ever one.
create or replace function public.owner_push_vapid(p_new jsonb default null) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare v text;
begin
  select decrypted_secret into v from vault.decrypted_secrets where name = 'owner_push_vapid';
  if v is not null or p_new is null then return v::jsonb; end if;
  if jsonb_typeof(p_new->'public') <> 'string' or jsonb_typeof(p_new->'private') <> 'string' then raise exception 'bad key pair'; end if;
  perform pg_advisory_xact_lock(hashtext('owner_push_vapid'));
  select decrypted_secret into v from vault.decrypted_secrets where name = 'owner_push_vapid';
  if v is not null then return v::jsonb; end if;
  perform vault.create_secret(jsonb_build_object('public', p_new->>'public', 'private', p_new->>'private')::text, 'owner_push_vapid', 'owner-push VAPID key pair');
  return jsonb_build_object('public', p_new->>'public', 'private', p_new->>'private');
end $$;
revoke all on function public.owner_push_vapid(jsonb) from public, anon, authenticated;

-- Calls owner-push /send only when something has waited at least 20 s (so a delivery's lines are grouped first).
-- Also clears sent messages after 30 days.
create or replace function public.owner_push_send_request() returns bigint
language plpgsql security definer set search_path to '' as $$
declare k text; rid bigint;
begin
  delete from public.owner_push_outbox where created_at < now() - interval '30 days';
  if coalesce((select value from public.app_config where key = 'owner_push'), 'off') <> 'on' then return null; end if;
  if not exists (select 1 from public.owner_push_outbox where sent_at is null and attempts < 5
                  and created_at < now() - interval '20 seconds' and created_at > now() - interval '2 days') then
    return null;
  end if;
  select decrypted_secret into k from vault.decrypted_secrets where name = 'owner_push_send_key';
  if k is null then return null; end if;
  select net.http_post(
    url := 'https://xcolpextsojdtbfscvse.supabase.co/functions/v1/owner-push/send',
    body := '{}'::jsonb,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-poppies-push-key', k),
    timeout_milliseconds := 30000) into rid;
  return rid;
end $$;
revoke all on function public.owner_push_send_request() from public, anon, authenticated;

do $g$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.owner_push_enqueue(text, text, text, text, text) to service_role;
    grant execute on function public.owner_push_send_key_ok(text) to service_role;
    grant execute on function public.owner_push_vapid(jsonb) to service_role;
  end if;
end $g$;

select cron.schedule('owner-push-send', '* * * * *', 'select public.owner_push_send_request();');
select cron.schedule('owner-push-health', '15 19,20 * * *', 'select public.owner_push_health();');

commit;
