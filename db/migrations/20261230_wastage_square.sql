-- Update the balance used by the existing Square writer. Never push all stock from a staff request.
begin;
alter table staff_waste.entries add column variation text;
alter table staff_waste.entries add column movement bigint unique;
alter table staff_waste.entries add constraint waste_movement_pair check (
  (square_status='Deduct from Square')=(movement is not null) and (variation is null)=(movement is null)
);
create function public.staff_waste_target(p_item bigint) returns jsonb
language sql stable security definer set search_path=pg_catalog,pg_temp as $target$
select jsonb_build_object('variation',p.square_variation_id,'unit',i.count_unit,'balance',p.qty)
from public.stock_items i join public.v_square_inventory_push p on p.stock_item_id=i.id
join public.square_variation_identity v on v.variation_id=p.square_variation_id and v.live and not v.is_archived
join public.v_stock_on_hand h on h.stock_item_id=i.id
where i.id=p_item and i.is_active and not i.archived and i.inventory_mode='scan'
  and i.department='Grocer' and i.category is distinct from 'Produce' and not coalesce(i.perishable_no_stock,false)
  and i.grams_per_count_unit=1 and i.count_unit in ('bag','bar','bottle','box','bunch','can','carton','each','jar','loaf','pack','strap','tin','twin pack')
  and coalesce(i.daily_waste_units,0)=0 and p.qty>0 and h.on_hand_base=p.qty
  and (h.last_counted_at is null or h.last_counted_at<now())
  and (select count(*) from public.square_sync_map m where m.sync_inventory and
       (m.stock_item_id=i.id or m.square_variation_id=p.square_variation_id))=1
  and not exists(select from square_count_guard.events e where e.variation=p.square_variation_id and e.outcome like 'review%')
  and not exists(select from public.delivery_tasks t where t.stock_item_id=i.id and t.status='open' and t.kind in ('count','boxsize'))
  and exists(select from square_count_guard.state where singleton and last_error is null
    and checked_at between now()-interval '45 minutes' and now())
  and (select status='ok' and not partial and ran_at between now()-interval '45 minutes' and now()
     and coalesce(inventory_status,200)=200 from public.square_poll_log where not dry_run order by ran_at desc limit 1)
$target$;
revoke all on function public.staff_waste_target(bigint) from public,anon,authenticated;
grant execute on function public.staff_waste_target(bigint) to service_role;
create or replace function public.staff_waste_log(p_entry jsonb) returns jsonb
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
  target jsonb;
  movement_id bigint;
  variation_id text;
begin
  if (k is not null and length(title) between 1 and 200 and length(who) between 1 and 100 and length(memo)<=240
      and dept in ('Grocer','Café','Kitchen','Gift','Nursery','Other')
      and amount>0 and amount<=99999 and trunc(amount,3)=amount
      and u in ('units','packs','kg','g','L','mL','portions') and (u not in ('units','packs') or trunc(amount)=amount)
      and why in ('Expired','Spoiled','Damaged','Prep loss','Unsold','Other')
      and sq in ('Deduct from Square','Check needed','Already adjusted','Not tracked')) is not true then
    return jsonb_build_object('error','Check the product, quantity, reason and staff name.'); end if;
  perform pg_advisory_xact_lock(hashtextextended(k::text,133));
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
  if sq='Deduct from Square' then
    if p_entry->'confirmed' is distinct from 'true'::jsonb or i is null or dept<>'Grocer' or u<>'units' or amount<>trunc(amount) then
      return jsonb_build_object('error','Select a matched Grocer product and whole selling units.'); end if;
    perform pg_advisory_xact_lock(hashtextextended('waste-stock-'||i,132));
    target:=public.staff_waste_target(i);
    variation_id:=target->>'variation';
    if variation_id is null or variation_id is distinct from p_entry->>'variation'
       or target->>'unit' is distinct from p_entry->>'selling_unit'
       or (target->>'balance')::numeric < amount then
      return jsonb_build_object('error','Stock or mapping needs checking. Reselect the product or save as Check needed.'); end if;
    insert into public.stock_ledger(stock_item_id,qty_base,movement_type,source,note,occurred_at)
      values(i,-amount,'waste','staff-waste:'||k,why,now()) returning id into movement_id;
    if (select p.qty from public.v_square_inventory_push p where p.stock_item_id=i and p.square_variation_id=variation_id)
        is distinct from (target->>'balance')::numeric-amount then
      raise exception 'Waste did not reconcile with outgoing Square balance'; end if;
  end if;
  insert into staff_waste.entries(op,item_id,item,department,qty,unit,reason,staff,note,square_status,variation,movement)
    values(k,i,title,dept,amount,u,why,who,memo,sq,variation_id,movement_id);
  return '{"saved":true}'::jsonb;
end $fn$;

create or replace function public.staff_waste_list(p_owner boolean) returns jsonb
language sql stable security definer set search_path=pg_catalog,pg_temp as $fn$
select coalesce(jsonb_agg(to_jsonb(t) order by t.logged desc),'[]'::jsonb) from (
  select case when e.movement is not null then
       case when exists(select from public.stock_ledger l where l.stock_item_id=e.item_id
         and l.movement_type='stocktake' and l.occurred_at>=e.logged) then 'Later stocktake applies'
       when not exists(select from public.v_square_inventory_push p where p.stock_item_id=e.item_id and p.square_variation_id=e.variation)
         or exists(select from square_count_guard.events g where g.variation=e.variation and g.outcome like 'review%') then 'Check Square sync'
       when exists(select from public.square_poll_log l where not l.dry_run and not l.partial and l.status='ok'
          and l.inventory_status=200 and l.ran_at>e.logged) then 'Deducted locally · Square sync ran'
       when e.logged<now()-interval '45 minutes' then 'Check Square sync'
       else 'Deducted locally · awaiting Square sync' end end as sync_note,
    e.logged,e.item,e.department,e.qty,e.unit,e.reason,e.square_status,e.decision,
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

create or replace function public.staff_waste_review(p_op uuid,p_decision text) returns boolean
language plpgsql security definer set search_path=pg_catalog,pg_temp as $fn$
begin
  if p_decision is null or p_decision not in ('Checked','Void') then return false; end if;
  update staff_waste.entries set decision=p_decision,reviewed=now()
    where op=p_op and decision is null and movement is null;
  return exists(select from staff_waste.entries where op=p_op and decision=p_decision);
end $fn$;
revoke all on function public.staff_waste_log(jsonb),public.staff_waste_list(boolean),public.staff_waste_review(uuid,text) from public,anon,authenticated;
grant execute on function public.staff_waste_log(jsonb),public.staff_waste_list(boolean),public.staff_waste_review(uuid,text) to service_role;
commit;
