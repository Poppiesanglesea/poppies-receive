-- Run in a transaction and roll back. No inventory writes.
begin;
do $test$
declare
  k uuid:=gen_random_uuid();
  b jsonb:=jsonb_build_object('op',k,'item','Fixture '||k,'department','Kitchen','qty',0.5,'unit','kg',
    'staff','Fixture','reason','Spoiled','square_status','Check needed','note','test');
  n int;
begin
  if has_function_privilege('anon','public.staff_waste_log(jsonb)','execute')
    or has_function_privilege('authenticated','public.staff_waste_review(uuid,text)','execute')
    or has_function_privilege('anon','public.staff_waste_list(boolean)','execute') then raise exception 'Access error'; end if;
  if not(public.staff_waste_log(b||'{"qty":0}') ? 'error') then raise exception 'Zero accepted'; end if;
  if public.staff_waste_log(b) is distinct from '{"saved":true}'::jsonb then raise exception 'Failed save'; end if;
  if public.staff_waste_log(b) is distinct from '{"saved":true}'::jsonb then raise exception 'Failed replay'; end if;
  if not(public.staff_waste_log(b||'{"qty":2}') ? 'error') then raise exception 'Conflict accepted'; end if;
  if not(public.staff_waste_log(b||jsonb_build_object('op',gen_random_uuid())) ? 'duplicate') then raise exception 'Missed duplicate'; end if;
  if exists(select from jsonb_array_elements(public.staff_waste_list(false)) x where x->>'staff' is not null or x->>'op' is not null or x->>'note' is not null) then raise exception 'Owner details disclosed'; end if;
  if not exists(select from jsonb_array_elements(public.staff_waste_list(true)) x where x->>'op'=k::text) then raise exception 'Missing entry'; end if;
  if not public.staff_waste_review(k,'Void') then raise exception 'Void failed'; end if;
  if public.staff_waste_review(k,'Checked') then raise exception 'Review conflict'; end if;
  select count(*) into n from staff_waste.entries where item=b->>'item';
  if n<>1 then raise exception 'Unexpected entry count'; end if;
end $test$;
rollback;
