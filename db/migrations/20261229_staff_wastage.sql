begin;
create schema if not exists staff_waste;
revoke all on schema staff_waste from public,anon,authenticated,service_role;
create table if not exists staff_waste.entries(
  op uuid primary key, logged timestamptz not null default now(),
  item_id bigint, item text not null, department text not null, qty numeric not null, unit text not null,
  reason text not null, staff text not null, note text not null,
  square_status text not null, decision text, reviewed timestamptz
);
alter table staff_waste.entries enable row level security;
revoke all on staff_waste.entries from public,anon,authenticated,service_role;

create function public.staff_waste_log(p_entry jsonb) returns jsonb
language plpgsql security definer set search_path=pg_catalog,pg_temp as $fn$
declare
  k uuid:=(p_entry->>'op')::uuid;
  i bigint:=(p_entry->>'item_id')::bigint;
  title text:=trim(p_entry->>'item');
  dept text:=p_entry->>'department';
  amount numeric:=(p_entry->>'qty')::numeric;
  u text:=p_entry->>'unit';
  why text:=p_entry->>'reason';
  who text:=trim(p_entry->>'staff');
  memo text:=coalesce(trim(p_entry->>'note'),'');
  sq text:=p_entry->>'square_status';
  prev staff_waste.entries%rowtype;
begin
  if (k is not null and length(title) between 1 and 200 and length(who) between 1 and 100 and length(memo)<=240
      and dept in ('Grocer','Café','Kitchen','Gift','Nursery','Other')
      and amount>0 and amount<=99999 and trunc(amount,3)=amount
      and u in ('units','packs','kg','g','L','mL','portions') and (u not in ('units','packs') or trunc(amount)=amount)
      and why in ('Expired','Spoiled','Damaged','Prep loss','Unsold','Other')
      and sq in ('Check needed','Already adjusted','Not tracked')) is not true then
    return jsonb_build_object('error','Check the product, quantity, reason and staff name.'); end if;
  perform pg_advisory_xact_lock(hashtextextended(lower(title),132));
  select * into prev from staff_waste.entries where op=k;
  if found then
    if row(prev.item_id,prev.item,prev.department,prev.qty,prev.unit,prev.reason,prev.staff,prev.note,prev.square_status)
       is distinct from row(i,title,dept,amount,u,why,who,memo,sq) then
      return jsonb_build_object('error','This reference was used already. Check recent wastage.'); end if;
    return '{"saved":true}'::jsonb;
  end if;
  if i is not null and not exists(select from public.stock_items where id=i and name=title and is_active and not archived) then
    return jsonb_build_object('error','Select the product again or enter it as unlisted.'); end if;
  if (p_entry->>'separate') is distinct from 'true' and exists(
    select from staff_waste.entries where lower(item)=lower(title) and qty=amount and unit=u
    and decision is distinct from 'Void' and logged>now()-interval '5 minutes') then
    return '{"duplicate":true}'::jsonb; end if;
  insert into staff_waste.entries(op,item_id,item,department,qty,unit,reason,staff,note,square_status)
    values(k,i,title,dept,amount,u,why,who,memo,sq);
  return '{"saved":true}'::jsonb;
end $fn$;

create function public.staff_waste_list(p_owner boolean) returns jsonb
language sql stable security definer set search_path=pg_catalog,pg_temp as $fn$
select coalesce(jsonb_agg(to_jsonb(t) order by t.logged desc),'[]'::jsonb) from (
  select e.logged,e.item,e.department,e.qty,e.unit,e.reason,e.square_status,e.decision,
    case when p_owner then e.op end op,case when p_owner then e.staff end staff,
    case when p_owner then e.note end note,
    case when p_owner then coalesce(i.daily_waste_units>0,false) end daily_allowance
  from staff_waste.entries e left join public.stock_items i on i.id=e.item_id
  where (p_owner and (e.logged>=now()-interval '28 days' or (e.decision is null and e.square_status='Check needed')))
     or (e.logged>=(date_trunc('day',now() at time zone 'Australia/Melbourne') at time zone 'Australia/Melbourne')
         and e.decision is distinct from 'Void')
  order by e.logged desc limit case when p_owner then null else 15 end
) t
$fn$;

create function public.staff_waste_review(p_op uuid,p_decision text) returns boolean
language plpgsql security definer set search_path=pg_catalog,pg_temp as $fn$
begin
  if p_decision is null or p_decision not in ('Checked','Void') then return false; end if;
  update staff_waste.entries set decision=p_decision,reviewed=now()
    where op=p_op and decision is null;
  return exists(select from staff_waste.entries where op=p_op and decision=p_decision);
end $fn$;
revoke all on function public.staff_waste_log(jsonb),public.staff_waste_list(boolean),public.staff_waste_review(uuid,text) from public,anon,authenticated;
grant execute on function public.staff_waste_log(jsonb),public.staff_waste_list(boolean),public.staff_waste_review(uuid,text) to service_role;
commit;
