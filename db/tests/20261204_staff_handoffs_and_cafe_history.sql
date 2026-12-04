-- Run as one transaction. All records are synthetic and rolled back.
begin;
do $p$
declare s text; u bigint; t bigint; res jsonb; entry jsonb; expected text; descr text;
begin
 foreach expected in array array['manual','automatic'] loop
   s:='qa-count-'||gen_random_uuid(); descr:='Sample '||s;
   insert into processed_invoices(source_id,supplier,invoice_number,invoice_date)
   values(s,'Workflow fixture',case when expected='automatic' then s else null end,current_date);
   insert into ingest_unmatched(source_tag,supplier,description,department,qty,unit,unit_price,invoice_date)
   values('invoice:'||s,'Workflow fixture',descr,'Grocer',1,'each',2,current_date) returning id into u;
   insert into invoice_lines(source_id,line_no,supplier,description,department,invoice_date,booked,qty)
   values(s,1,'Workflow fixture',descr,'Grocer',current_date,false,1);
   insert into delivery_tasks(source_id,kind,unmatched_id,info) values(s,'count',u,jsonb_build_object('description',descr)) returning id into t;
   res:=delivery_count_answer(t,null,1,'Fixture','unit: each');
   if res->>'setup' is distinct from expected or (select answer->>'setup' from delivery_tasks where id=t) is distinct from expected then raise exception 'Setup outcome % mismatch: %',expected,res; end if;
   if delivery_count_answer(t,null,1,'Fixture','unit: each')->>'error' is distinct from 'Already answered.' then raise exception 'Duplicate count accepted'; end if;
   if expected='automatic' then
     select x into entry from jsonb_array_elements(delivery_recent_list(null)->'recent') x where x->>'id'=s;
     if entry->'setups'->0->>'description' is distinct from descr or entry->'setups'->0->>'setup_status' is distinct from 'pending' then raise exception 'Missing Recent deliveries status: %',entry; end if;
   end if;
 end loop;
end $p$;
do $p$
declare s text := 'qa-mixed-'||gen_random_uuid(); row_data jsonb; staff jsonb; owner_view jsonb;
begin
  insert into invoice_lines(source_id,line_no,supplier,description,department,invoice_date,booked,qty,line_total_ex_gst)
    values(s,1,'Workflow fixture','Paper cup','Cafe',current_date,false,2,4),
          (s,2,'Workflow fixture','Jar','Grocer',current_date,false,1,6);
  select x into row_data from jsonb_array_elements(delivery_recent_list(null)->'recent') x where x->>'id'=s;
  if row_data->'depts' is distinct from '["Cafe","Grocer"]'::jsonb or row_data->>'lines' is distinct from '2'
    then raise exception 'Mixed recent invoice failed'; end if;
  staff := delivery_invoice_lines(s,false); owner_view := delivery_invoice_lines(s,true);
  if staff ? 'total_ex' or jsonb_array_length(staff->'lines') is distinct from 2
     or exists(select 1 from jsonb_array_elements(staff->'lines') x where x ?| array['line_total_ex_gst','unit_price_ex_gst'])
     or (owner_view->>'total_ex')::numeric is distinct from 10 then raise exception 'Mixed invoice detail failed'; end if;
  update invoice_lines set invoice_date=current_date-35 where source_id=s;
  select x into row_data from jsonb_array_elements(delivery_recent_list(to_char(current_date-35,'YYYY-MM'))->'rows') x where x->>'id'=s;
  if row_data->'depts' is distinct from '["Cafe","Grocer"]'::jsonb then raise exception 'Mixed archive failed'; end if;
end $p$;
select true as workflow_and_cafe_checks_passed;
rollback;
