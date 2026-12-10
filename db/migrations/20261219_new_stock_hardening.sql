-- New-product set-up hardening (10 Dec 2026, Josh: "automate and harden" after the Biodynamic sweet potato sat waiting
-- on Josh all day with nobody told).
-- 1. Josh's typed shelf price counts as his approval: new_stock_apply no longer sends a line with josh_price back to
--    "needs_josh" just because the set-up was under 0.8 sure. Lines the set-up could not decide at all ("unsure",
--    "not_stock") still stop. Exact text replacement, refused unless the live body is the md5 it was written against.
--    Old body backed up as 'pre-new-stock-hardening-2026-12-10'.
-- 2. A 15-minute pg_cron job runs the new-stock-setup sweep (receipts still "pending" or "failed" after 5 minutes), so a
--    lost hand-off is retried without someone opening Recent deliveries. It authenticates with its own random key, made
--    here in Vault and never shown: new-stock-setup v8 lets that key run { sweep } and nothing else, checked by
--    new_stock_sweep_key_ok() (service_role only). Release order: deploy new-stock-setup v8 FIRST (older versions answer
--    the cron with 401, which is harmless but useless).
-- 3. shift_handover's "Done today" count rows also carry answer.setup_status (new-stock-setup v8 writes it), so the page
--    says "waiting on Josh" instead of "being set up automatically" once the set-up has stopped. One key added (exact
--    text replacement, md5-guarded); old body backed up under the same label.
do $guard$ begin
  if to_regprocedure('public.new_stock_sweep_key_ok(text)') is not null then
    raise exception 'new_stock_hardening refused: already applied';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.new_stock_apply(bigint,boolean)'))
     is distinct from '9d3f3aa83147541fd535961892ae8f34' then
    raise exception 'new_stock_hardening refused: new_stock_apply is not the version this was written against';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.shift_handover(timestamptz)'))
     is distinct from '9968045e71658fcf317afa6156157368' then
    raise exception 'new_stock_hardening refused: shift_handover is not the version this was written against';
  end if;
end $guard$;

insert into function_backup (label, fn_name, signature, definition)
select 'pre-new-stock-hardening-2026-12-10', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p where p.oid in ('public.new_stock_apply(bigint,boolean)'::regprocedure, 'public.shift_handover(timestamptz)'::regprocedure)
   and not exists (select 1 from function_backup b where b.label = 'pre-new-stock-hardening-2026-12-10');

-- 1. Josh's price = approval
do $patch$
declare
  d text := pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure);
  old_txt text := $o$  if v_action not in ('new_item', 'new_variation') or coalesce((d->>'confidence')::numeric, 0) < 0.8 then$o$;
  new_txt text := $n$  -- 10 Dec 2026 (Josh): a shelf price Josh typed for this line is his approval of the set-up shown to him.
  if v_action not in ('new_item', 'new_variation') or (coalesce((d->>'confidence')::numeric, 0) < 0.8 and l.josh_price is null) then$n$;
begin
  if (length(d) - length(replace(d, old_txt, ''))) / length(old_txt) <> 1 then
    raise exception 'new_stock_hardening refused: confidence check not found exactly once';
  end if;
  execute replace(d, old_txt, new_txt);
end $patch$;

-- 3. "Done today" shows the real set-up state
do $patch3$
declare
  d text := pg_get_functiondef('public.shift_handover(timestamptz)'::regprocedure);
  old_txt text := $o$'setup', t.answer->>'setup',$o$;
  new_txt text := $n$'setup', t.answer->>'setup', 'setup_status', t.answer->>'setup_status',$n$;
begin
  if (length(d) - length(replace(d, old_txt, ''))) / length(old_txt) <> 1 then
    raise exception 'new_stock_hardening refused: shift_handover setup key not found exactly once';
  end if;
  execute replace(d, old_txt, new_txt);
end $patch3$;

-- 2. Sweep every 15 minutes
do $k$ begin
  if not exists (select 1 from vault.secrets where name = 'new_stock_sweep_key') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'new_stock_sweep_key',
      'new-stock-setup cron sweep only (20261219_new_stock_hardening)');
  end if;
end $k$;

create or replace function public.new_stock_sweep_key_ok(p_key text) returns boolean
language plpgsql stable security definer set search_path to '' as $$
declare k text; r int := 0;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'new_stock_sweep_key';
  if k is null or p_key is null or length(p_key) <> length(k) then return false; end if;
  for i in 1..length(k) loop r := r | (ascii(substr(k, i, 1)) # ascii(substr(p_key, i, 1))); end loop;
  return r = 0;
end $$;
revoke all on function public.new_stock_sweep_key_ok(text) from public, anon, authenticated;

create or replace function public.new_stock_sweep_request() returns bigint
language plpgsql security definer set search_path to '' as $$
declare k text; rid bigint;
begin
  -- nothing waiting: no call (keeps the Edge function idle almost all the time)
  if not exists (select 1 from public.delivery_receipts r where r.status = 'submitted' and not coalesce(r.is_fixture, false)
                  and r.setup_status in ('pending', 'failed') and r.submitted_at < now() - interval '5 minutes') then
    return null;
  end if;
  select decrypted_secret into k from vault.decrypted_secrets where name = 'new_stock_sweep_key';
  select net.http_post(
    url := 'https://xcolpextsojdtbfscvse.supabase.co/functions/v1/new-stock-setup',
    body := jsonb_build_object('sweep', true),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-poppies-sweep-key', k),
    timeout_milliseconds := 140000) into rid;
  return rid;
end $$;
revoke all on function public.new_stock_sweep_request() from public, anon, authenticated;

do $g$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.new_stock_sweep_key_ok(text) to service_role;
  end if;
end $g$;

select cron.schedule('new-stock-sweep', '*/15 * * * *', 'select public.new_stock_sweep_request();');
