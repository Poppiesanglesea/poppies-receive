-- Install alongside the existing Square order poll. No extra writer or public RPC.
create schema square_count_guard;
revoke all on schema square_count_guard from public,anon,authenticated,service_role;
create table square_count_guard.state(
 singleton boolean primary key default true check(singleton),
 location_id text not null, through_at timestamptz not null, scan_xid xid8,
 last_error text, checked_at timestamptz, imported integer not null default 0
);
create table square_count_guard.events(
 event_id text primary key, variation text not null, item_id bigint,
 counted_at timestamptz not null, units numeric, outcome text not null,
 recorded_at timestamptz not null default clock_timestamp()
);
alter table square_count_guard.state enable row level security;
alter table square_count_guard.events enable row level security;
revoke all on all tables in schema square_count_guard from public,anon,authenticated,service_role;
-- Derive the store from the installed writer. Refuse a different writer layout.
insert into square_count_guard.state(location_id,through_at)
select substring(pg_get_functiondef('public.push_inventory_to_square()'::regprocedure)
 from $pat$'location_id',\s*'([A-Z0-9]+)'$pat$),
 greatest('2026-12-15T04:34:00Z'::timestamptz,now()-interval '1 hour');

create function square_count_guard.accept_count(c jsonb, loc text) returns integer
language plpgsql set search_path=pg_catalog, square_count_guard as $fn$
declare
 v text:=c->>'catalog_object_id'; ev text:=c->>'id'; t timestamptz;
 u numeric; item bigint; matches int; eligible boolean; outcome_text text;
begin
 if c->>'location_id' is distinct from loc or v is null or ev is null then
   raise exception 'Malformed Square physical count';
 end if;
 if c#>>'{source,name}'='Poppie''s Inventory Sync' and c#>>'{source,product}'='EXTERNAL_API' then return 0; end if;
 if exists(select from events where event_id=ev) then return 0; end if;
 select count(*),min(i.id),bool_and(i.is_active and not i.archived and i.inventory_mode='scan'
   and i.grams_per_count_unit=1 and not coalesce(i.perishable_no_stock,false))
 into matches,item,eligible
 from public.square_sync_map m join public.stock_items i on i.id=m.stock_item_id
 where m.sync_inventory and m.square_variation_id=v and i.department='Grocer' and i.category is distinct from 'Produce';
 if matches=0 then return 0; end if;
 t:=(c->>'occurred_at')::timestamptz;
 u:=(c->>'quantity')::numeric;
 if t is null or t>clock_timestamp() then raise exception 'Invalid count time'; end if;
 if matches<>1 or eligible is not true or (select count(*) from public.square_sync_map m where m.sync_inventory and (m.stock_item_id=item or m.square_variation_id=v))<>1 then
   outcome_text:='review_mapping';
 elsif c->>'state' is distinct from 'IN_STOCK' or nullif(c->>'team_member_id','') is null
    or c#>>'{source,product}'='EXTERNAL_API' or u is null or u<0 or u>99999 or u<>trunc(u) then
   outcome_text:='review_count';
 elsif exists(select from public.stock_ledger where source='square-count:'||ev) then
   outcome_text:='recovered';
 elsif exists(select from public.stock_ledger where stock_item_id=item and movement_type='stocktake' and occurred_at>t) then
   outcome_text:='superseded';
 elsif exists(select from public.stock_ledger where stock_item_id=item and occurred_at=t) then
   outcome_text:='review_tie';
 else
   insert into public.stock_ledger(stock_item_id,qty_base,occurred_at,movement_type,source,note)
   values(item,u,t,'stocktake','square-count:'||ev,'Square staff physical count');
   outcome_text:='imported';
   update events set outcome='superseded' where variation=v and counted_at<t and outcome like 'review%';
 end if;
 insert into events(event_id,variation,item_id,counted_at,units,outcome) values(ev,v,item,t,u,outcome_text);
 return (outcome_text='imported')::int;
end $fn$;

create function square_count_guard.pull() returns boolean
language plpgsql set search_path=pg_catalog,square_count_guard as $fn$
declare
 st state%rowtype; req jsonb; resp jsonb; change jsonb; next_page text;
 pages int:=0; n int:=0; stop_at timestamptz:=statement_timestamp();
begin
 if not pg_try_advisory_xact_lock(77125011) then return false; end if;
 select * into strict st from state where singleton for update;
 if st.scan_xid=pg_current_xact_id() then return st.last_error is null; end if;
 begin
   req:=jsonb_build_object('location_ids',jsonb_build_array(st.location_id),'types',jsonb_build_array('PHYSICAL_COUNT'),
     'updated_after',to_char(st.through_at at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"'),'limit',1000);
   loop
     pages:=pages+1;
     if pages>40 then raise exception 'Count page limit'; end if;
     resp:=public.square_api('POST','/v2/inventory/changes/batch-retrieve',req);
     if resp->>'status' is distinct from '200' or jsonb_typeof(resp->'body') is distinct from 'object'
       or coalesce(jsonb_array_length(resp#>'{body,errors}'),0)>0
       or coalesce(jsonb_typeof(resp#>'{body,changes}'),'array')<>'array' then
       raise exception 'Invalid Square count response (%)',resp->>'status';
     end if;
     for change in select value from jsonb_array_elements(resp#>'{body,changes}') loop
       n:=n+accept_count(change->'physical_count',st.location_id);
     end loop;
     next_page:=nullif(resp#>>'{body,cursor}','');
     exit when next_page is null;
     req:=req||jsonb_build_object('cursor',next_page);
   end loop;
   update state set through_at=greatest(through_at,stop_at-interval '15 minutes'),scan_xid=pg_current_xact_id(),
     checked_at=clock_timestamp(),last_error=null,imported=imported+n;
   return true;
 exception when others then
   update state set last_error=left(sqlerrm,180),checked_at=clock_timestamp(),scan_xid=pg_current_xact_id();
   return false;
 end;
end $fn$;
revoke all on all functions in schema square_count_guard from public,anon,authenticated,service_role;

-- Preserve the installed sales processing, grants, IDs, batch sizing and idempotency.
do $patch$
declare
 writer text:=pg_get_functiondef('public.push_inventory_to_square()'::regprocedure);
 poll text:=pg_get_functiondef('public.poll_square_orders(boolean,integer,timestamptz,boolean)'::regprocedure);
begin
 if position('v_ts := to_char(now()' in writer)=0 or position('from v_square_inventory_push p' in writer)=0
    or position('if not p_dry_run and p_push_inventory then' in poll)=0 then
   raise exception 'Unexpected Square functions';
 end if;
 writer:=replace(writer,'v_ts := to_char(now()', $guard$if not square_count_guard.pull() then
   return jsonb_build_object('status',503,'pushed',0,'error','Square count verification failed');
 end if;
 v_ts := to_char(now()$guard$);
 writer:=replace(writer,'from v_square_inventory_push p',$guard$from v_square_inventory_push p
       where not exists(select from square_count_guard.events e where e.variation=p.square_variation_id and e.outcome like 'review%')$guard$);
 poll:=replace(poll,'if not p_dry_run and p_push_inventory then',$guard$if not p_dry_run and p_push_inventory then
    if v_partial or not square_count_guard.pull() then
      v_push := jsonb_build_object('status',503,'pushed',0,'error','Inventory verification incomplete');
    else$guard$);
 if position('v_push := push_inventory_to_square();' in poll)=0 then raise exception 'Unexpected inventory call'; end if;
 poll:=replace(poll,'v_push := push_inventory_to_square();','v_push := push_inventory_to_square(); end if;');
 execute writer;
 execute poll;
end $patch$;
-- Exercise against an eligible variation, rollback the test event and count.
do $verify$
declare
 loc text; var text; event jsonb; test_id text:=gen_random_uuid()::text;
begin
 select location_id into strict loc from square_count_guard.state;
 select m.square_variation_id into strict var from public.square_sync_map m join public.stock_items i on i.id=m.stock_item_id
   where m.sync_inventory and i.is_active and not i.archived and i.department='Grocer' and i.inventory_mode='scan'
   and i.grams_per_count_unit=1 and i.category is distinct from 'Produce' and not coalesce(i.perishable_no_stock,false)
   and length(m.square_variation_id)>10 and (select count(*) from public.square_sync_map b where b.sync_inventory and
      (b.stock_item_id=m.stock_item_id or b.square_variation_id=m.square_variation_id))=1 limit 1;
 event:=jsonb_build_object('id',test_id,'catalog_object_id',var,'team_member_id','fixture',
    'location_id',loc,'state','IN_STOCK','quantity','0','occurred_at',clock_timestamp());
 begin
   if square_count_guard.accept_count(event||'{"source":{"name":"Poppie''s Inventory Sync","product":"EXTERNAL_API"}}'::jsonb,loc)<>0 then raise exception 'loop'; end if;
   if square_count_guard.accept_count(event,loc)<>1 then raise exception 'missed zero'; end if;
   if square_count_guard.accept_count(event,loc)<>0 then raise exception 'duplicate'; end if;
   if square_count_guard.accept_count((event-'team_member_id')||jsonb_build_object('id',test_id||'b'),loc)<>0 then raise exception 'accepted invalid'; end if;
   if not exists(select from square_count_guard.events where event_id=test_id||'b' and outcome='review_count') then raise exception 'unverified count'; end if;
   raise exception using errcode='Z1234',message='discard test';
 exception when sqlstate 'Z1234' then null;
 end;
 if exists(select from public.stock_ledger where source='square-count:'||test_id) then raise exception 'fixture retained'; end if;
 if not square_count_guard.pull() then raise exception 'First read failed: %',(select last_error from square_count_guard.state); end if;
end $verify$;
