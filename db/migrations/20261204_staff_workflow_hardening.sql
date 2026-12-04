-- Preserve the original substring behaviour for existing administrative ignore rules.
alter table public.ingest_ignore add column exact_line boolean not null default false;
alter table public.ingest_ignore add constraint ingest_ignore_exact_fields check
  (not exact_line or (nullif(btrim(supplier),'') is not null and nullif(btrim(match_text),'') is not null));
create unique index ingest_ignore_exact_identity on public.ingest_ignore
  (lower(btrim(supplier)), lower(btrim(match_text))) where exact_line;

create function public.invoice_ignore_matches(is_exact boolean, rule_supplier text, rule_text text, supplier_name text, description text)
returns boolean language sql stable security invoker set search_path = public as $fn$
  select case when is_exact then
      lower(btrim(rule_supplier)) = lower(btrim(canonical_supplier(supplier_name)))
      and lower(btrim(rule_text)) = lower(btrim(regexp_replace(description,'\s*\[UNRESOLVED UNIT:[^\]]*\]$','')))
    else (rule_supplier is null or supplier_name ilike '%'||rule_supplier||'%')
      and (rule_text is null or description ilike '%'||rule_text||'%') end
$fn$;

-- Use guarded edits to retain unrelated changes to the live ingestion engine.
do $migration$
declare d text; patched text;
begin
  d := pg_get_functiondef('public.delivery_app_selfcheck()'::regprocedure);
  patched := replace(d, $before$select 'service_role cannot execute ' || sig from fn where not has_function_privilege('service_role', oid, 'execute')$before$, $after$select 'service_role cannot execute ' || sig from fn where not has_function_privilege('service_role', oid, 'execute')
     and oid <> all (array['public.delivery_cafe_line_ok(bigint)'::regprocedure,'public.delivery_cafe_check(bigint,jsonb)'::regprocedure,'public.delivery_cafe_item_json(bigint,text)'::regprocedure])
  union all
  select 'service_role can directly execute internal helper ' || sig from fn
   where oid = any (array['public.delivery_cafe_line_ok(bigint)'::regprocedure,'public.delivery_cafe_check(bigint,jsonb)'::regprocedure,'public.delivery_cafe_item_json(bigint,text)'::regprocedure]) and has_function_privilege('service_role', oid, 'execute')$after$);
  if patched=d then raise exception 'Unexpected delivery_app_selfcheck definition'; end if;
  d := patched;
  execute d;

  d := pg_get_functiondef('public.delivery_cafe_check(bigint,jsonb)'::regprocedure);
  patched := replace(d, $before$  v_dry := map_unmatched(p_unmatched_id, si.id, v_pack, v_match, null, true, null);$before$, $after$  if delivery_is_one_off_line(u.description) then
    v_dry := jsonb_build_object('status','dry_run',
      'would_create_map', jsonb_build_object('match_text',u.description),
      'would_book', jsonb_build_array(jsonb_build_object('id',u.id,'invoice_date',u.invoice_date,
        'qty',u.qty,'description',u.description,'unit_price',u.unit_price)),
      'overlapping_mappings','[]'::jsonb,'map_already_exists',false);
    v_warn := array_append(v_warn,'This match applies to this invoice line only.');
  else
  v_dry := map_unmatched(p_unmatched_id, si.id, v_pack, v_match, null, true, null);
  end if;$after$);
  if patched=d then raise exception 'Unexpected delivery_cafe_check definition'; end if;
  d := patched;
  execute d;

  d := pg_get_functiondef('public.delivery_book_one_off(bigint,bigint,numeric)'::regprocedure);
  patched := replace(d, $before$  v_res := ingest_invoice_line$before$, $after$  if (select r.map_id from match_product_map(u.supplier,v_desc,u.sku,u.department) r where r.rank=1)
       is distinct from v_map then
    delete from supplier_product_map where id=v_map;
    return jsonb_build_object('status','conflicting_mapping');
  end if;
  v_res := ingest_invoice_line$after$);
  if patched=d then raise exception 'Unexpected delivery_book_one_off definition'; end if;
  d := patched;
  execute d;

  d := pg_get_functiondef('public.delivery_cafe_answer(bigint,text,jsonb,uuid,text)'::regprocedure);
  patched := replace(d, $before$insert into ingest_ignore (supplier, match_text, reason)
        select canonical_supplier(u.supplier), regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', ''),
               'owner app ' || to_char(now() at time zone 'Australia/Melbourne', 'DD Mon YYYY') || ': ' || v_reason
         where not exists (select 1 from ingest_ignore i where lower(i.supplier) = lower(canonical_supplier(u.supplier))
                             and lower(i.match_text) = lower(regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '')));
$before$, $after$insert into ingest_ignore (supplier, match_text, reason, exact_line)
        values (canonical_supplier(u.supplier), btrim(regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '')),
                'owner app ' || to_char(now() at time zone 'Australia/Melbourne', 'DD Mon YYYY') || ': ' || v_reason, true)
        on conflict (lower(btrim(supplier)), lower(btrim(match_text))) where exact_line do nothing;
$after$);
  if patched=d then raise exception 'Unexpected delivery_cafe_answer definition'; end if;
  d := patched;
  patched := replace(d, $before$      v_res := map_unmatched(p_unmatched_id, (v_chk->>'stock_item_id')::bigint, (v_chk->>'pack_base')::numeric,
                             v_chk->>'match_text', null, false, null);$before$, $after$      select * into u from ingest_unmatched where id = p_unmatched_id for update;
      if delivery_is_one_off_line(u.description) then
        v_res := delivery_book_one_off(u.id, (v_chk->>'stock_item_id')::bigint, (v_chk->>'pack_base')::numeric);
        v_res := v_res || jsonb_build_object('stock_item',v_chk->>'stock_item',
                      'lines_price_only_no_qty',case when u.qty is null then 1 else 0 end);
      else
        v_res := map_unmatched(p_unmatched_id, (v_chk->>'stock_item_id')::bigint, (v_chk->>'pack_base')::numeric,
                             v_chk->>'match_text', null, false, null);
      end if;$after$);
  if patched=d then raise exception 'Unexpected delivery_cafe_answer definition'; end if;
  d := patched;
  patched := replace(d, $before$  select result into v_prev from delivery_cafe_answers where op_id = p_op_id;
  if found then return coalesce(v_prev, jsonb_build_object('ok', false, 'code', 'uncertain')); end if;
  perform pg_advisory_xact_lock(hashtext('delivery_cafe_answer'), p_unmatched_id::int);$before$, $after$  perform pg_advisory_xact_lock(hashtextextended(p_op_id::text, 0));
  select * into u from delivery_cafe_answers where op_id = p_op_id;
  if found then
    if u.unmatched_id is distinct from p_unmatched_id or u.action is distinct from p_action
       or u.body is distinct from coalesce(p_body,'{}'::jsonb) then
      return jsonb_build_object('ok',false,'code','op_conflict','error','This answer changed. Check it again.');
    end if;
    return coalesce(u.result,jsonb_build_object('ok',false,'code','uncertain'));
  end if;
  perform pg_advisory_xact_lock(hashtext('delivery_cafe_answer'), p_unmatched_id::int);$after$);
  if patched=d then raise exception 'Unexpected delivery_cafe_answer definition'; end if;
  d := patched;
  execute d;

  d := pg_get_functiondef('public.ingest_invoice_line(text,text,numeric,date,numeric,text,text,text,text)'::regprocedure);
  patched := replace(d, $before$where (ig.supplier is null or p_supplier ilike '%'||ig.supplier||'%')
                  and (ig.match_text is null or p_description ilike '%'||ig.match_text||'%')$before$, $after$where public.invoice_ignore_matches(ig.exact_line, ig.supplier, ig.match_text, p_supplier, p_description)$after$);
  if patched=d then raise exception 'Unexpected ingest_invoice_line definition'; end if;
  d := patched;
  execute d;

  d := pg_get_functiondef('public.delivery_count_answer(bigint,bigint,numeric,text,text)'::regprocedure);
  patched := replace(d, $before$    return jsonb_build_object('ok', true, 'status', 'escalated', 'receipt_id'$before$, $after$    if not coalesce((v_ns->>'ok')::boolean, false) then
      update delivery_tasks set answer = answer || jsonb_build_object('setup','manual') where id = t.id;
    end if;
    return jsonb_build_object('ok', true, 'status', 'escalated', 'receipt_id'$after$);
  if patched=d then raise exception 'Unexpected delivery_count_answer definition'; end if;
  d := patched;
  execute d;

  d := pg_get_viewdef('public.v_ingest_unmatched_live'::regclass,true);
  patched := replace(d,$before$(g.supplier IS NULL OR a.supplier ~~* (('%'::text || g.supplier) || '%'::text)) AND (g.match_text IS NULL OR a.description ~~* (('%'::text || g.match_text) || '%'::text))$before$,$after$public.invoice_ignore_matches(g.exact_line,g.supplier,g.match_text,a.supplier,a.description)$after$);
  if patched=d then raise exception 'Unexpected v_ingest_unmatched_live definition'; end if;
  execute 'create or replace view public.v_ingest_unmatched_live as ' || patched;

  d := pg_get_viewdef('public.v_ingest_unmatched_open'::regclass,true);
  patched := replace(d,$before$(g.supplier IS NULL OR n.supplier ~~* (('%'::text || g.supplier) || '%'::text)) AND (g.match_text IS NULL OR n.description ~~* (('%'::text || g.match_text) || '%'::text))$before$,$after$public.invoice_ignore_matches(g.exact_line,g.supplier,g.match_text,n.supplier,n.description)$after$);
  if patched=d then raise exception 'Unexpected v_ingest_unmatched_open definition'; end if;
  execute 'create or replace view public.v_ingest_unmatched_open as ' || patched;

  if not (public.delivery_app_selfcheck()->>'ok')::boolean then raise exception 'Delivery health check failed'; end if;
end $migration$;

-- The nested transaction deliberately rolls back all synthetic records.
do $test$
declare supplier_name text := 'Workflow fixture ' || gen_random_uuid();
  fee text := 'Fixture 5%_charge'; generic text := 'Sundry ' || gen_random_uuid();
  line_id bigint; sibling bigint; item bigint; res jsonb; preview jsonb;
  op uuid := gen_random_uuid(); body jsonb; untouched bigint;
begin
  begin
    if not invoice_ignore_matches(false,'fixture','charge',supplier_name,'part charge extra')
       or invoice_ignore_matches(true,supplier_name,fee,supplier_name,fee||' extra')
       or invoice_ignore_matches(true,supplier_name,fee,supplier_name||' Extra',fee)
       or invoice_ignore_matches(true,supplier_name,fee,supplier_name,'Fixture 55Xcharge')
       or not invoice_ignore_matches(true,supplier_name,fee,supplier_name,upper(fee)||' [UNRESOLVED UNIT: box]') then
      raise exception 'Ignore matching contracts failed';
    end if;
    insert into ingest_unmatched(supplier,description,department) values(supplier_name,fee,'Cafe') returning id into line_id;
    body := jsonb_build_object('reason','fixture','ignore_future',true);
    res := delivery_cafe_answer(line_id,'not_stock',body,op,'Fixture');
    if res->>'ok' is distinct from 'true' then raise exception 'Exact ignore creation failed: %',res; end if;
    if delivery_cafe_answer(line_id,'not_stock',body,op,'Fixture') is distinct from res
       or delivery_cafe_answer(line_id,'not_stock',body||'{"reason":"changed"}',op,'Fixture')->>'code' is distinct from 'op_conflict' then
      raise exception 'Answer replay failed';
    end if;
    insert into ingest_unmatched(supplier,description,department) values(supplier_name,fee||' extra','Cafe') returning id into untouched;
    insert into ingest_unmatched(supplier,description,department) values(supplier_name,upper(fee),'Cafe') returning id into sibling;
    if exists(select 1 from v_ingest_unmatched_open where id=sibling) or not exists(select 1 from v_ingest_unmatched_open where id=untouched)
       or exists(select 1 from v_ingest_unmatched_live where supplier=supplier_name and lower(description)=lower(fee))
       or not exists(select 1 from v_ingest_unmatched_live where supplier=supplier_name and description=fee||' extra') then
      raise exception 'Unmatched views disagree with exact ignore';
    end if;
    perform ingest_invoice_line(supplier_name,fee,null,current_date,null,'fixture-exact',null,null,'Cafe');
    if exists(select 1 from ingest_unmatched where source_tag='fixture-exact' and supplier=supplier_name) then raise exception 'Reader queued exact ignore'; end if;
    perform ingest_invoice_line(supplier_name,fee||' extended',null,current_date,null,'fixture-longer',null,null,'Cafe');
    if not exists(select 1 from ingest_unmatched where description=fee||' extended' and supplier=supplier_name) then raise exception 'Reader lost longer description'; end if;
    insert into stock_items(name,department,count_unit,grams_per_count_unit) values(supplier_name,'Cafe','each',1) returning id into item;
    insert into ingest_unmatched(supplier,description,department,source_tag,invoice_date,qty) values(supplier_name,generic,'Cafe','fixture-a',current_date,2) returning id into line_id;
    insert into ingest_unmatched(supplier,description,department,source_tag,invoice_date,qty) values(supplier_name,generic,'Cafe','fixture-b',current_date-1,3) returning id into sibling;
    body := jsonb_build_object('stock_item_id',item,'count_per_invoice_unit',1,'match_text',generic);
    preview := delivery_cafe_preview(line_id,body);
    if jsonb_array_length(preview->'would_book') is distinct from 1 then raise exception 'One-off preview failed: %',preview; end if;
    res := delivery_cafe_answer(line_id,'map',body,gen_random_uuid(),'Fixture');
    if res->>'ok' is distinct from 'true' or exists(select 1 from supplier_product_map where supplier=supplier_name)
       or exists(select 1 from ingest_unmatched where id=sibling and resolved_at is not null)
       or not exists(select 1 from ingest_unmatched where id=line_id and resolved_stock_item_id=item)
       then raise exception 'One-off booking failed: %',res; end if;
    raise exception using errcode='Z4801',message='rollback successful fixtures';
  exception when sqlstate 'Z4801' then null;
  end;
  if exists(select 1 from ingest_ignore where supplier=supplier_name) then raise exception 'Fixture leaked'; end if;
end $test$;