-- Made-up rows for scripts/smoke-owner.mjs with OWNER_DB. DISPOSABLE PostgreSQL only.
create or replace function pg_temp.d(n int) returns date language sql as $$ select (now() at time zone 'Australia/Melbourne')::date + n $$;
create or replace function pg_temp.wd(n int) returns text language sql as $$ select to_char(pg_temp.d(n), 'Dy') $$;
update app_config set value = 'Fern,Rach,Sam,Josh' where key = 'delivery_staff_names';
insert into suppliers(name) values ('Baker South'), ('Gumtree Dairy'), ('Synthetic Dry Goods');
select order_schedule_upsert('Baker South', '{"order_days":["Mon"],"delivery_days":["Tue"],"order_channel":"phone"}'), order_schedule_upsert('Gumtree Dairy', '{"delivery_days":["Mon"]}');
insert into order_requests(free_text, department, qty_hint, requested_by, op_id, op_body, requested_at) values ('Lemons','Grocer','1 tray','Fern',gen_random_uuid(),'{}',now()-interval '4 hours'),
  ('Rolled oats 1 kg','Grocer','6','Rach',gen_random_uuid(),'{}',now()-interval '26 hours'), ('Terracotta pot 20 cm','Garden',null,'Sam',gen_random_uuid(),'{}',now()-interval '50 hours');
insert into kitchen.requests(item,item_key,qty,area,status,requested_by,requested_at,changed_by,changed_at) values ('Lemon','lemon','2 kg','Kitchen','open','Alex',now(),'Alex',now()), ('Oat milk','milk oat','1 carton','Café','open','Casey',now(),'Casey',now()),
  ('Baking paper','baking paper','2 rolls',null,'ordered','Alex',now()-interval '2 days','Alex',now()-interval '1 day');
select shift_note_add(gen_random_uuid(),'unfinished','Grocer','Ask Josh: Can we put the bruised pears out at half price?',null,null,null,null,null,'Fern'), shift_note_add(gen_random_uuid(),'unfinished','Grocer','Coolroom door seal is loose.',null,null,null,null,null,'Sam');
select calendar_note_add(gen_random_uuid(),'reminder','Garden',null,'Water the front pots','weekly','{1,4}',pg_temp.d(0),null,'Josh',true);
insert into staff_waste.entries(op,logged,item,department,qty,unit,reason,staff,note,square_status) values (gen_random_uuid(),now()-interval '4 hours','Sourdough loaf','Cafe',3,'units','Unsold','Rach','','Check needed'), (gen_random_uuid(),now()-interval '1 day','Strawberries','Grocer',1.5,'kg','Spoiled','Fern','','Check needed');
insert into kitchen.devices(public_key,paired_at,last_seen,name,opens,apps,pin,buyer_until) values ('{}',now(),now(),'Shop counter','grocer','{shop,kitchen}','x',null), ('{}',now(),now(),'Pass bench','kitchen','{kitchen}','x',now()+interval '1 hour');
insert into kitchen.schedule(doc) select jsonb_build_object('staff','["Alex","Casey"]'::jsonb,'suppliers','["Baker","Gumtree Dairy"]'::jsonb,'closures','[]'::jsonb,'not_known','[]'::jsonb,
  'standing',jsonb_build_array(jsonb_build_object('supplier','Gumtree Dairy','days',jsonb_build_array(pg_temp.wd(0),pg_temp.wd(3)),'start',pg_temp.d(-60),'source','Demo','checked_on',pg_temp.d(-3),'lines','[{"item":"Butter","qty":2,"unit":"kg","area":"Kitchen"}]'::jsonb)),
  'dated',jsonb_build_array(jsonb_build_object('supplier','Gumtree Dairy','date',pg_temp.d(3),'kind','cancelled','source','Demo','checked_on',pg_temp.d(-1))));
insert into kitchen.mail(message_id,sent_at,read_at,parser,kind,supplier,subject,reason) values ('e0000001',now()-interval '7 hours',now(),1,'review','Gumtree Dairy','Holiday delivery times','The app couldn''t tell which days.');
insert into kitchen.mail(message_id,sent_at,read_at,parser,kind,supplier,delivery_date,confirmed,lines) values ('d0000001',now()-interval '5 hours',now(),1,'order','Gumtree Dairy',pg_temp.d(0),'all','[{"item":"Butter","qty":4,"unit":"kg","area":"Kitchen"}]');
insert into kitchen.mail_checks(at,ok,found) values (now()-interval '20 minutes',true,2);
insert into reporting.refresh_log(refreshed_at) values (now()); insert into square_poll_log(ran_at,status) values (now(),'ok'); insert into deputy_sync_runs(finished_at,status) values (now()-interval '9 hours','ok'); insert into xero_sync_state values ('Invoices',now());
insert into reporting.mv_daily_sales_dept select pg_temp.d(-n), x.k, x.s from generate_series(1,60) n, (values ('Cafe',1800),('Grocer',1100),('Garden',200),('Gift Store',300)) x(k,s);
insert into labour_daily select pg_temp.d(-n), x.k, x.h, x.c from generate_series(5,40) n, (values ('Cafe',10,300),('Kitchen',9,280),('Retail',6,170),('Gifts/Garden',4,110)) x(k,h,c);
insert into v_xero_stock_purchases_daily select pg_temp.d(-n), 'Cafe', 500 from generate_series(-4,60,4) n;
insert into reporting.mv_weekly_dept_pnl select w, w+6, 'Cafe', 100, 80, 27 from generate_series(date_trunc('week',pg_temp.d(-40)::timestamp)::date, pg_temp.d(0), interval '7 days') g, lateral (select g::date w) x;
insert into labour_shifts_api(employee_name,area,cal_date,start_time,end_time,total_time,time_approved) values ('Alex','Kitchen',pg_temp.d(-1),now()-interval '34 hours',now()-interval '26 hours',7.5,true), ('Casey','Cafe',pg_temp.d(-1),now()-interval '34 hours',null,null,false);
