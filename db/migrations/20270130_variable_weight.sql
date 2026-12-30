-- Owner-only. The installation does not call Square or change ledger balances.
create table public.weight_products(
 sid bigint primary key, vid text unique not null, sku text unique not null check(sku ~ '^[0-9]{5}$'),
 rate integer not null check(rate>0), tested_at timestamptz
);
insert into public.weight_products(sid,vid,sku,rate) values
(1509,'YO66AUEVUPBZIIG66WSGNHVA','00022',3719),
(1510,'TEON4JNASDJ3HJY4DD2ZFFYG','01024',3917),
(1511,'MI7XLVFCHNMZZ23V4WZPCDVA','01060',3868),
(1512,'X3QLDCAM6HNREOOU5SNNP26K','00003',7782),
(1513,'676FWDBPZ2TWP7NAP7GWR235','00350',5818),
(1514,'TCQ5YWJQWZVQQY4MRNKEAFNR','00389',6881),
(1596,'ACFFSISIYVY2UOYF3X5VNMNG','00005',5325),
(1604,'FBOG7SYCYDUT4MYK7PQ4RKWE','01216',3658),
(1608,'B2VRBT4324NULOAZMQ72HBWZ','01261',4259),
(1609,'Z5JGIX57ZBDYEZWRLH5MOKQJ','01260',4039),
(3257,'NUF5CIJRWNYOSZU5A4Q3VLXA','37400',2049);
create table public.weight_changes(
 op uuid primary key default gen_random_uuid(), created_at timestamptz not null default now(),
 sid bigint not null, sku text not null, before_state jsonb not null, payload jsonb not null,
 state text not null default 'preview' check(state in ('preview','pending','done','conflict'))
);
alter table public.weight_products enable row level security;
alter table public.weight_changes enable row level security;
revoke all on public.weight_products,public.weight_changes from public,anon,authenticated;
grant select,insert,update on public.weight_products,public.weight_changes to service_role;
create unique index weight_one_inflight on public.weight_changes(state) where state='pending';

-- Guard only the reviewed live definition, including pending switches.
do $guard$
declare f regprocedure:='public.sync_guard(boolean)'::regprocedure;
begin
 if (select md5(prosrc) from pg_proc where oid=f)<>'5e29f040bb6c8758ed33502f0138cb00' then raise exception 'Review nightly guard drift'; end if;
 execute replace(pg_get_functiondef(f),$prior$
     -- Cherry Tree price-embedded cuts: deduct grams locally, never auto-enable whole-unit pushes.
     and m.stock_item_id not in (1509,1510,1511,1512,1513,1514,1596,1604,1608,1609)$prior$,
 $next$
     -- Keep fractional products out of automatic whole-unit sync.
     and not exists(select 1 from public.weight_products w where w.sid=m.stock_item_id)
     and not exists(select 1 from public.weight_changes w where w.sid=m.stock_item_id and w.state='pending')$next$);
 if position('public.weight_products' in pg_get_functiondef(f))=0 then raise exception 'Guard missing';end if;
end $guard$;

create function public.weight_manager(action text,input jsonb default '{}') returns jsonb
language plpgsql security invoker set search_path=public,pg_temp as $manager$
declare
 k text:=input->>'sku'; item bigint; rate_c int; grams int; code text; cost int; vid_ text;
 inv record; info jsonb; obj jsonb; vendor jsonb; vd jsonb; resp jsonb; plan jsonb; pre jsonb;
 ticket weight_changes%rowtype; kg constant text:='BWNXTQMOA4YQGUGYPTZFA6NB'; base jsonb;
 rawsku text; expected jsonb;
begin
 if action='list' then
  return jsonb_build_object('pending',(select op from weight_changes where state='pending'),
   'pendingName',(select before_state->>'name' from weight_changes where state='pending'),
   'rows',(select jsonb_agg(jsonb_build_object('sku',w.sku,'name',s.name,'rate',w.rate,
    'tested',w.tested_at,'grams',h.on_hand_base,'invoice',i.invoice_date,
    'alert',concat_ws(' · ',
     case when v.price*100 is distinct from w.rate or v.sku is distinct from w.sku or not coalesce(v.live,false) or v.is_archived then 'Check Square' end,
     case when (select count(*) from square_sales_map a where a.active and a.square_variation_id=w.vid)<>1
        or not exists(select from square_sales_map a where a.active and a.square_variation_id=w.vid and a.retail_stock_item_id=w.sid and a.retail_units_base=1000)
        or exists(select from square_sync_map m where m.stock_item_id=w.sid and m.sync_inventory)
        or s.grams_per_count_unit is distinct from 1000 or not coalesce(s.track_stock,false)
        or (w.sku<>'37400' and not exists(select from square_sync_map m where m.stock_item_id=w.sid and m.square_variation_id=w.vid and not m.sync_inventory))
        then 'Check mapping' end,
     case when h.on_hand_base<0 then 'Recount stock' end,
     case when w.sku<>'37400' and round(i.unit_price_printed*130) is distinct from w.rate then 'Check invoice rate' end,
     case when exists(select from square_variation_identity x where x.variation_id<>w.vid and (ltrim(x.sku,'0')=ltrim(w.sku,'0') or x.upc like '29'||w.sku||'%')) then 'SKU conflict' end
    )) order by w.sku)
    from weight_products w left join stock_items s on s.id=w.sid left join square_variation_identity v on v.variation_id=w.vid
    left join v_stock_on_hand h on h.stock_item_id=w.sid
    left join lateral (select invoice_date,unit_price_printed from invoice_lines where stock_item_id=w.sid and unit_price_printed>0 order by invoice_date desc nulls last,id desc limit 1)i on true));
 end if;
 if action='tested' then
  update weight_products set tested_at=now() where sku=k and rate=(input->>'rate')::int;
  if not found then raise exception 'Refresh first';end if;
  return '{"ok":true}';
 end if;
 if action in ('approve','finish') then
   perform pg_advisory_xact_lock(2187649,30);
   select * into strict ticket from weight_changes where op=(input->>'op')::uuid for update;
   if ticket.state='done' then return '{"done":true}';end if;
   if ticket.state='pending' and action='approve' then return '{"pending":true}';end if;
   if action='approve' then
     if ticket.state<>'preview' or ticket.created_at<now()-interval '10 minutes' then raise exception 'Preview expired';end if;
     input:=ticket.before_state->'label'; k:=ticket.sku;
   end if;
 end if;
 if action in ('preview','approve') then
   code:=input->>'code'; grams:=(input->>'grams')::int; rate_c:=(input->>'rate')::int;
   if code is null or code!~'^29[0-9]{11}$' or k is distinct from substr(code,3,5) or k in ('00000','37400')
      or (select sum(substr(code,n,1)::int*(case when n%2=0 then 3 else 1 end))%10 from generate_series(1,13)n)<>0
      or grams is null or grams not between 1 and 99999 or rate_c is null or rate_c not between 1 and 99999
      or round(substr(code,8,5)::numeric*1000/rate_c)<>grams
      or round(grams::numeric*rate_c/1000)<>substr(code,8,5)::numeric then raise exception 'Check label';end if;
   if exists(select from weight_changes where state='pending') then raise exception 'Pending change';end if;
   if exists(select from weight_products where sku=k) then raise exception 'Already registered';end if;
   if (select count(*) from weight_products where sku<>'37400')>=14 then raise exception 'Profile full';end if;
   select jsonb_agg(sku order by sku) into base from weight_products;
   select s.id,v.variation_id,v.sku,jsonb_build_object('name',s.name,'price',s.retail_sell_price,'units',a.retail_units_base,
    'sync',m.sync_inventory,'note',m.note,'vid',v.variation_id,'base',base,'label',input)
   into strict item,vid_,rawsku,pre
   from square_variation_identity v join square_sync_map m on m.square_variation_id=v.variation_id
   join stock_items s on s.id=m.stock_item_id join square_sales_map a on a.square_variation_id=v.variation_id
   where v.live and not v.is_archived and s.is_active and not s.archived and s.department='Grocer'
     and s.track_stock and s.count_unit='kg' and s.grams_per_count_unit=1000 and s.inventory_mode='scan'
     and a.active and a.retail_stock_item_id=s.id and a.menu_item_id is null and a.retail_units_base>0 and not m.sync_price
     and v.item_name ilike 'Cherry Tree%' and (
       (v.sku ~ '^[0-9]{1,5}$' and lpad(v.sku,5,'0')=k)
       or (nullif(v.sku,'') is null and exists(
         select from invoice_lines il where il.stock_item_id=s.id and il.supplier='Cherry Tree Organics'
           and il.sku ~ '^[0-9]{1,5}$' and lpad(il.sku,5,'0')=k)));
   if not exists(select from supplier_product_map where stock_item_id=item and pack_grams=1000)
     or exists(select from supplier_product_map where stock_item_id=item and pack_grams is distinct from 1000) then raise exception 'Check supplier units';end if;
   if exists(select from weight_products where sid=item or vid=vid_) or
     exists(select from square_variation_identity v where v.variation_id<>vid_ and
       (ltrim(v.sku,'0')=ltrim(k,'0') or ltrim(v.upc,'0')=ltrim(k,'0') or v.upc like '29'||k||'%' or v.sku like '29'||k||'%' or v.upc like '02'||k||'%' or v.sku like '02'||k||'%'))
     or (select count(*) from square_sales_map where active and (square_variation_id=vid_ or retail_stock_item_id=item))<>1
     or (select count(*) from square_sync_map where stock_item_id=item or square_variation_id=vid_)<>1
     then raise exception 'SKU or mapping conflict';end if;
   select id,invoice_date,unit_price_printed,description,sku,supplier into strict inv from invoice_lines
    where stock_item_id=item and unit_price_printed>0 order by invoice_date desc nulls last,id desc limit 1;
   cost:=round(inv.unit_price_printed*100);
   if cost is null or cost<=0 or inv.supplier is distinct from 'Cherry Tree Organics' or ltrim(inv.sku,'0') is distinct from ltrim(k,'0')
      or inv.invoice_date is null or round(cost*1.30)<>rate_c then raise exception 'Check invoice rate or SKU';end if;
   resp:=square_api('GET','/v2/catalog/object/'||vid_);
   obj:=resp#>'{body,object}'; info:=obj->'item_variation_data';
   if resp->>'status' is distinct from '200' or obj->>'id' is distinct from vid_ or obj->>'version' is null
     or nullif(info->>'sku','') is distinct from nullif(rawsku,'') or info->>'pricing_type' is distinct from 'VARIABLE_PRICING'
     or info->>'measurement_unit_id' is not null or coalesce((obj->>'is_deleted')::boolean,false)
     or coalesce(jsonb_array_length(info->'item_variation_vendor_infos'),0)<>1
     or exists(select from jsonb_array_elements(info->'location_overrides') o where (o-'location_id'-'track_inventory'-'sold_out')<>'{}' or (o->>'sold_out')::boolean)
     then raise exception 'Review Square variation or sold-out settings';end if;
   vendor:=info#>'{item_variation_vendor_infos,0}'; vd:=vendor->'item_variation_vendor_info_data';
   if vd->>'vendor_id' is distinct from 'XFDQAI6FSVUYT64F' or vd->>'item_variation_id' is distinct from vid_
      or vendor->>'id' is null or vendor->>'version' is null then raise exception 'Vendor mismatch';end if;
   pre:=pre||jsonb_build_object('object',obj,'invoice',to_jsonb(inv));
   info:=(info-'item_variation_vendor_infos'-'location_overrides'-'default_unit_cost')||jsonb_build_object('sku',k,'track_inventory',false,
      'measurement_unit_id',kg,'pricing_type','FIXED_PRICING','price_money',jsonb_build_object('amount',rate_c,'currency','AUD'));
   vendor:=jsonb_set(vendor,'{item_variation_vendor_info_data,price_money}',jsonb_build_object('amount',cost,'currency','AUD'));
   plan:=jsonb_build_array(jsonb_set(obj,'{item_variation_data}',info),vendor);
   if action='preview' then
     insert into weight_changes(sid,sku,before_state,payload) values(item,k,pre,plan) returning * into ticket;
     return jsonb_build_object('op',ticket.op,'name',pre->>'name','invoice',inv.invoice_date,'description',inv.description,
      'cost',cost,'sku',k,'base',base,'oldSku',coalesce(nullif(rawsku,''),'Unassigned'));
   end if;
   if ticket.before_state<>pre or ticket.payload<>plan or ticket.sid<>item then raise exception 'Stale preview';end if;
   update weight_changes set state='pending' where op=ticket.op;
   update square_sync_map set sync_inventory=false where stock_item_id=item and square_variation_id=vid_;
   return '{"pending":true}';
 end if;
 if action='finish' and ticket.state='pending' then
   vid_:=ticket.before_state->>'vid';item:=ticket.sid;
   perform 1 from square_sales_map where square_variation_id=vid_ and active and retail_stock_item_id=item
     and retail_units_base=(ticket.before_state->>'units')::numeric for update;
   if not found then raise exception 'Mapping changed';end if;
   perform 1 from square_sync_map where stock_item_id=item and square_variation_id=vid_ and not sync_inventory and not sync_price for update;
   if not found then raise exception 'Sync changed';end if;
   perform 1 from stock_items where id=item and is_active and not archived and grams_per_count_unit=1000
     and retail_sell_price is not distinct from (ticket.before_state->>'price')::numeric for update;
   if not found then raise exception 'Stock changed';end if;
   expected:=ticket.payload#>'{0,item_variation_data}';
   -- One atomic Square batch. Read before retrying any uncertain response.
   for attempt in 1..2 loop
     resp:=square_api('GET','/v2/catalog/object/'||vid_);
     obj:=resp#>'{body,object}';info:=obj->'item_variation_data';
     if resp->>'status' is distinct from '200' or obj->>'id' is distinct from vid_ then return '{"pending":true}';end if;
     exit when info->>'sku'=ticket.sku and info->>'measurement_unit_id'=kg and info->>'pricing_type'='FIXED_PRICING'
       and info->'price_money'=expected->'price_money' and not coalesce((info->>'track_inventory')::boolean,false)
       and not exists(select from jsonb_array_elements(info->'location_overrides') o where (o->>'track_inventory')::boolean)
       and info#>'{item_variation_vendor_infos,0,item_variation_vendor_info_data,price_money}'=ticket.payload#>'{1,item_variation_vendor_info_data,price_money}'
       and info#>>'{item_variation_vendor_infos,0,id}'=ticket.payload#>>'{1,id}';
     if attempt=2 or obj is distinct from ticket.before_state->'object' or ticket.created_at<now()-interval '15 minutes' then
       return '{"pending":true}';
     end if;
     if (select id from invoice_lines where stock_item_id=item and unit_price_printed>0 order by invoice_date desc nulls last,id desc limit 1)
        is distinct from (ticket.before_state#>>'{invoice,id}')::bigint then raise exception 'Stale preview';end if;
     resp:=square_api('POST','/v2/catalog/batch-upsert',jsonb_build_object('idempotency_key',ticket.op::text,
         'batches',jsonb_build_array(jsonb_build_object('objects',ticket.payload))));
     if resp->>'status' in ('400','409','422') then
       update weight_changes set state='conflict' where op=ticket.op;
       update square_sync_map set sync_inventory=(ticket.before_state->>'sync')::boolean where stock_item_id=item;
       return '{"conflict":true}';
     end if;
   end loop;
   rate_c:=(expected#>>'{price_money,amount}')::int;
   insert into weight_products(sid,vid,sku,rate) values(item,vid_,ticket.sku,rate_c);
   update square_sales_map set retail_units_base=1000 where square_variation_id=vid_ and active and retail_stock_item_id=item;
   update stock_items set retail_sell_price=rate_c/100.0 where id=item;
   update square_sync_map set note='Variable weight per kg. Whole-unit sync disabled. Previous: '||coalesce(note,'') where stock_item_id=item;
   update weight_changes set state='done' where op=ticket.op;
   return '{"done":true}';
 end if;
 raise exception 'Unknown weight action';
end $manager$;
revoke execute on function public.weight_manager(text,jsonb) from public,anon,authenticated;
grant execute on function public.weight_manager(text,jsonb) to service_role;
