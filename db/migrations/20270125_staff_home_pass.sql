-- Staff Home passes (25 Dec 2026, Claude). STAGED, not applied. Needs the kitchen app's db/004_home.sql first.
-- delivery-app asks this one yes/no question. It reads the kitchen app's device list and changes nothing.
create or replace function public.staff_shop_pass(p_sha256 text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from kitchen.passes p join kitchen.devices d on d.id = p.device_id
    where p.sha256 = p_sha256 and p.expires_at > now()
      and d.revoked_at is null and d.locked_at is null and 'shop' = any (d.apps))
$$;
revoke all on function public.staff_shop_pass(text) from public, anon, authenticated;
grant execute on function public.staff_shop_pass(text) to service_role;
