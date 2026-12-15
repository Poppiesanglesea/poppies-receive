-- Transactional test only. No external calls or commits.
begin;
do $test$
declare
  k uuid:=gen_random_uuid(); i bigint; title text; before_qty numeric; t jsonb; b jsonb; after_qty numeric;
begin
  select p.stock_item_id,p.name,p.qty into strict i,title,before_qty from public.v_square_inventory_push p
    where p.qty>=3 and public.staff_waste_target(p.stock_item_id) is not null limit 1;
  t:=public.staff_waste_target(i);
  b:=jsonb_build_object('op',k,'item_id',i,'item',title,'department','Grocer','qty','2','unit','units',
    'confirmed',true,'staff','Fixture','reason','Spoiled','square_status','Deduct from Square','variation',t->>'variation',
    'selling_unit',t->>'unit','note','test');
  if not(public.staff_waste_log(b-'confirmed') ? 'error') then raise exception 'No confirmation'; end if;
  if not(public.staff_waste_log(b||'{"variation":"wrong"}') ? 'error') then raise exception 'Stale mapping'; end if;
  if not(public.staff_waste_log(b||'{"unit":"kg"}') ? 'error') then raise exception 'Bad unit'; end if;
  if not(public.staff_waste_log(b||jsonb_build_object('qty',before_qty+1)) ? 'error') then raise exception 'Excess loss'; end if;
  if public.staff_waste_log(b) is distinct from '{"saved":true}'::jsonb then raise exception 'Failed save'; end if;
  if public.staff_waste_log(b) is distinct from '{"saved":true}'::jsonb then raise exception 'Failed replay'; end if;
  if public.staff_waste_review(k,'Void') then raise exception 'Voided deduction'; end if;
  if not(public.staff_waste_log(b||jsonb_build_object('op',gen_random_uuid())) ? 'duplicate') then raise exception 'Duplicate missed'; end if;
  if not(public.staff_waste_log(b||jsonb_build_object('op',gen_random_uuid(),'qty',1,'square_status','Already adjusted')) ? 'saved') then raise exception 'Log failed'; end if;
  select qty into strict after_qty from public.v_square_inventory_push where stock_item_id=i;
  if after_qty<>before_qty-2 or (select count(*) from public.stock_ledger where source='staff-waste:'||k)<>1 then raise exception 'Unexpected deduction'; end if;
  raise notice 'Verified outgoing quantity';
end $test$;
select e.qty as discarded,p.qty as outgoing,p.qty+e.qty as original,e.square_status from staff_waste.entries e
  join public.v_square_inventory_push p on p.stock_item_id=e.item_id where e.movement is not null and e.staff='Fixture';
rollback;
