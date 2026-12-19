-- 20270117_owner_push_grants — fix for 20270116_owner_push (19 Dec 2026, found on release).
-- This project gives the service role no default table rights, so owner-push couldn't read its own queue
-- (live: "permission denied for table owner_push_outbox"). The service role also only reads app_config, so Josh's
-- per-alert switches now save through a narrow function instead of a table write.
grant select, insert, update, delete on public.owner_push_subscriptions, public.owner_push_outbox to service_role;

create or replace function public.owner_push_set_kinds(p_kinds text[]) returns text[]
language plpgsql security definer set search_path to '' as $$
declare v text[];
begin
  if exists (select 1 from unnest(coalesce(p_kinds, '{}')) k where k not in ('new_product', 'ask_josh', 'health')) then
    raise exception 'unknown alert kind';
  end if;
  select coalesce(array_agg(k order by array_position(array['new_product', 'ask_josh', 'health'], k)), '{}') into v
    from (select distinct unnest(coalesce(p_kinds, '{}')) k) x;
  update public.app_config set value = array_to_string(v, ','), updated_at = now() where key = 'owner_push_kinds';
  if not found then
    insert into public.app_config (key, value, note) values ('owner_push_kinds', array_to_string(v, ','), 'Which iPhone alerts Josh wants (owner-push).');
  end if;
  return v;
end $$;
revoke all on function public.owner_push_set_kinds(text[]) from public, anon, authenticated;
grant execute on function public.owner_push_set_kinds(text[]) to service_role;
