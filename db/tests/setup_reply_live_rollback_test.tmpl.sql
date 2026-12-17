-- 17 Dec 2026 (Josh): Stage 1 test of 20270112_setup_reply against LIVE data, Square mocked, everything rolled back.
-- Build the runnable file with: python3 db/tests/build_setup_reply_test.py > /tmp/setup_reply_test.sql
-- The whole test is ONE do-block that always ends by raising 'SETUP_REPLY_TEST <json>', so nothing it does is ever
-- committed: not the mock, not the fixtures, not the migration, not the rollbacks. public.square_api is replaced by a
-- mock for the length of the transaction, and the mock raises on any call it doesn't expect, so no request reaches Square.
do $t$
declare
  md_apply0 text := md5(pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure));
  md_wire0 text := md5(pg_get_functiondef('public.new_stock_wire(bigint)'::regprocedure));
  md_cand0 text := md5(pg_get_functiondef('public.new_stock_candidates(text,text)'::regprocedure));
  pre jsonb := '{}'; post jsonb := '{}'; res jsonb := '{}'; x jsonb; k text; n int; ok boolean;
begin
  if to_regprocedure('public.new_stock_name_blank(bigint)') is not null then raise exception 'already applied'; end if;

  create temp table sq_calls(method text, path text, body jsonb) on commit drop;
  create temp table sq_objs(id text primary key, obj jsonb) on commit drop;
  create temp table sq_cfg(k text primary key, v text) on commit drop;
  -- the real Square object of Green Grove - Licorice Strap (one option, blank name), read 17 Dec 2026
  insert into sq_objs values ('2SFRXPKYLLLA3IWG5TSFA564', $o$__REAL_OBJECT__$o$::jsonb);

  execute $mock$
  create or replace function public.square_api(p_method text, p_path text, p_body jsonb default null) returns jsonb
  language plpgsql security definer set search_path to 'public', 'pg_temp' as $f$
  declare n int; o jsonb; id text;
  begin
    insert into sq_calls values (p_method, p_path, p_body);
    select count(*) into n from sq_calls;
    if p_method = 'GET' and p_path like '/v2/catalog/object/%' then
      id := split_part(split_part(p_path, '/', 5), '?', 1);
      select obj into o from sq_objs where sq_objs.id = split_part(split_part(p_path, '/', 5), '?', 1);
      if o is null then return jsonb_build_object('status', 404, 'body', '{}'::jsonb); end if;
      return jsonb_build_object('status', 200, 'body', jsonb_build_object('object', o));
    elsif p_method = 'POST' and p_path = '/v2/catalog/object' then
      o := p_body->'object';
      if o->>'id' = '#var' then
        return jsonb_build_object('status', 200, 'body', jsonb_build_object('catalog_object', jsonb_build_object('type', 'ITEM_VARIATION', 'id', 'MOCKVAR' || n)));
      elsif o->>'id' = '#item' then
        return jsonb_build_object('status', 200, 'body', jsonb_build_object('catalog_object', jsonb_build_object('type', 'ITEM', 'id', 'MOCKITEM' || n,
          'item_data', jsonb_build_object('variations', jsonb_build_array(jsonb_build_object('id', 'MOCKVAR' || n))))));
      end if;
      if (select v from sq_cfg where k = 'rename') = 'fail' then return jsonb_build_object('status', 400, 'body', '{"errors":[{"code":"BAD_REQUEST"}]}'::jsonb); end if;
      if (select v from sq_cfg where k = 'rename') = 'raise' then raise exception 'mock: connection dropped'; end if;
      update sq_objs set obj = jsonb_set(o, '{version}', to_jsonb((o->>'version')::bigint + 1)) where sq_objs.id = o->>'id';
      if not found then raise exception 'mock: upsert of unknown object %', o->>'id'; end if;
      return jsonb_build_object('status', 200, 'body', jsonb_build_object('catalog_object', o));
    elsif p_method = 'POST' and p_path = '/v2/catalog/batch-upsert' then
      return jsonb_build_object('status', 200, 'body', '{}'::jsonb);
    end if;
    raise exception 'mock: unexpected Square call % %', p_method, p_path;
  end $f$ $mock$;

  -- one staff set-up, run through new_stock_apply + new_stock_wire exactly as new-stock-setup does (live mode).
  -- Returns what happened with ids taken out, so the same case can be compared before and after the migration.
  execute $case$
  create function pg_temp.run_case(p_kind text, p_extra jsonb default '{}') returns jsonb language plpgsql as $f$
  declare rid uuid; lid bigint; d jsonb; i jsonb; a jsonb; w jsonb; l new_stock_lines; out jsonb; si stock_items;
  begin
    insert into delivery_receipts (source_id, supplier, department, status, staff_edits, submitted_lines)
    values ('zz-setup-reply-test-' || p_kind, 'Biodynamic', 'Grocer', 'submitted', '{"invoice_date":"2026-12-17"}', '[]') returning id into rid;
    i := jsonb_build_object('source', 'invoice', 'description', 'ZZ TEST ' || upper(p_kind) || ' 330G', 'unit_price', 2.84, 'qty', 6);
    d := case p_kind
      when 'var_blank' then jsonb_build_object('action', 'new_variation', 'item_name', 'Green Grove - Licorice Strap', 'square_item_id', 'IVZC22NJGR37VGX3S6TBDPZC',
             'variation_name', 'Raspberry 330g', 'blank_sibling_name', '250g', 'sibling_stock_item_id', 1251, 'units_per_invoice_unit', 1, 'unit_cost_ex', 2.84,
             'taxable', true, 'confidence', 0.95, 'reason', 'r')
      when 'var_two' then jsonb_build_object('action', 'new_variation', 'item_name', 'Nutrisoy - Tofu', 'square_item_id', '2UQ3RIO3I4BJFRIWIFBTVNHN',
             'variation_name', 'ZZ Smoked 330g', 'blank_sibling_name', 'Plain', 'units_per_invoice_unit', 1, 'unit_cost_ex', 2.84, 'taxable', true, 'confidence', 0.95, 'reason', 'r')
      when 'item' then jsonb_build_object('action', 'new_item', 'item_name', 'ZZ Test - Snack', 'variation_name', 'Regular', 'category_id', 'PIHARO5ESXWPVSZ7IHXCFQEA',
             'units_per_invoice_unit', 1, 'unit_cost_ex', 2.84, 'taxable', true, 'confidence', 0.95, 'reason', 'r')
      when 'known_staff' then jsonb_build_object('action', 'known', 'existing_stock_item_id', 1251, 'units_per_invoice_unit', 1, 'confidence', 0.9, 'reason', 'r')
      when 'low_conf' then jsonb_build_object('action', 'new_item', 'item_name', 'ZZ Test - Unsure', 'category_id', 'PIHARO5ESXWPVSZ7IHXCFQEA', 'unit_cost_ex', 2.84,
             'confidence', 0.6, 'doubt', 'tile', 'reason', 'Not sure which tile')
      when 'not_stock' then jsonb_build_object('action', 'not_stock', 'confidence', 0.95, 'reason', 'freight')
    end;
    if p_kind = 'known_staff' then i := i || '{"staff_units_per_invoice_unit": 12}'; end if;
    i := i || coalesce(p_extra->'input', '{}');
    insert into new_stock_lines (receipt_id, line_no, input, decision, josh_price, decided_at)
    values (rid, 1, i, d, nullif(p_extra->>'josh_price', '')::numeric, now()) returning id into lid;
    a := new_stock_apply(lid, false);
    if a->>'status' = 'square_created' then w := new_stock_wire(lid); end if;
    select * into l from new_stock_lines where id = lid;
    select * into si from stock_items where id = l.stock_item_id;
    out := jsonb_build_object('apply', a - 'square_item_id' - 'square_variation_id', 'wire', coalesce(w - 'stock_item_id', 'null'),
      'status', l.status, 'note', l.note, 'sku', l.sku, 'price', l.price,
      'result', coalesce(l.result, '{}') - 'idempotency_key' - 'replay',
      'stock', case when si.id is null then null else jsonb_build_object('name', si.name, 'retail_sell_price', si.retail_sell_price, 'label', si.variation_label,
               'new', si.id <> 1251) end,
      'sales_map', (select jsonb_agg(jsonb_build_object('item', m.square_item_name, 'var', m.square_variation_name, 'base', m.retail_units_base))
                      from square_sales_map m where m.square_variation_id = l.square_variation_id),
      'map', (select jsonb_agg(jsonb_build_object('pack', p.pack_grams, 'origin', p.origin)) from supplier_product_map p where p.origin_line_id = lid),
      'calls', (select coalesce(jsonb_agg(jsonb_build_object('m', c.method, 'p', c.path, 'b', c.body - 'idempotency_key')), '[]') from sq_calls c),
      'line_id', lid);
    return out;
  end $f$ $case$;

  -- normalise for before/after comparison: drop the parts the migration is meant to add
  execute $nm$
  create function pg_temp.base(x jsonb) returns jsonb language sql as $f$
    select x - 'line_id' || jsonb_build_object('result', (x->'result') - 'blank_original',
      'calls', coalesce((select jsonb_agg(c) from jsonb_array_elements(x->'calls') c
                          where not (c->>'m' = 'GET' or (c->>'m' = 'POST' and c->'b'->'object'->>'id' not like '#%' and c->>'p' = '/v2/catalog/object'))), '[]'))
  $f$ $nm$;

  -- 1. BEFORE the migration: today's behaviour of each staff case (each in its own rolled-back sub-transaction)
  foreach k in array array['var_blank', 'var_two', 'item', 'known_staff', 'low_conf', 'not_stock'] loop
    begin x := pg_temp.run_case(k); pre := pre || jsonb_build_object(k, x); raise exception 'case_done';
    exception when others then if sqlerrm <> 'case_done' then res := res || jsonb_build_object('ERROR_pre_' || k, sqlerrm); end if; end;
  end loop;

  -- 2. the migration
  execute $mig$__MIGRATION_0110__$mig$;
  res := res || jsonb_build_object('grants', (select jsonb_build_object('anon', has_function_privilege('anon', 'public.new_stock_name_blank(bigint)', 'execute'),
           'authenticated', has_function_privilege('authenticated', 'public.new_stock_name_blank(bigint)', 'execute'),
           'service_role', has_function_privilege('service_role', 'public.new_stock_name_blank(bigint)', 'execute'))));

  -- 3. AFTER: the same staff cases must behave exactly as before, apart from naming the blank original
  foreach k in array array['var_blank', 'var_two', 'item', 'known_staff', 'low_conf', 'not_stock'] loop
    begin x := pg_temp.run_case(k); post := post || jsonb_build_object(k, x);
      if k = 'var_blank' then
        -- 3a. the rename: only the name changed, against the real Square object
        res := res || jsonb_build_object('rename_body_equals_real_object_except_name',
          (select (c.body->'object') - 'item_variation_data' = ($o$__REAL_OBJECT__$o$::jsonb) - 'item_variation_data'
              and (c.body->'object'->'item_variation_data') - 'name' = (($o$__REAL_OBJECT__$o$::jsonb)->'item_variation_data') - 'name'
              and c.body->'object'->'item_variation_data'->>'name' = '250g'
             from sq_calls c where c.method = 'POST' and c.body->'object'->>'id' = '2SFRXPKYLLLA3IWG5TSFA564'),
          'rename_mirror', (select jsonb_build_object('identity', (select variation_name from square_variation_identity where variation_id = '2SFRXPKYLLLA3IWG5TSFA564'),
             'sales_map', (select square_variation_name from square_sales_map where square_variation_id = '2SFRXPKYLLLA3IWG5TSFA564'),
             'stock_label', (select variation_label from stock_items where id = 1251),
             'stock_price', (select retail_sell_price from stock_items where id = 1251))));
        -- 3b. double tap after it is created: no second Square create, no second wiring
        n := (select count(*) from sq_calls);
        x := jsonb_build_object('apply_again', new_stock_apply((post->k->>'line_id')::bigint, false), 'wire_again', new_stock_wire((post->k->>'line_id')::bigint));
        res := res || jsonb_build_object('double_tap_after_created', x || jsonb_build_object('new_square_calls', (select count(*) from sq_calls) - n));
        -- 3c. the v8 josh_price route without the status guard, worst case: status forced back to pending after create
        update new_stock_lines set status = 'pending', josh_price = 5.5 where id = (post->k->>'line_id')::bigint;
        n := (select count(*) from sq_calls);
        x := new_stock_apply((post->k->>'line_id')::bigint, false);
        res := res || jsonb_build_object('reset_to_pending_after_create', jsonb_build_object('apply', x,
          'square_creates', (select count(*) from sq_calls where (sq_calls.body->'object'->>'id') like '#%') ,
          'new_square_calls_before_rewire', (select count(*) from sq_calls) - n));
      end if;
      raise exception 'case_done';
    exception when others then if sqlerrm <> 'case_done' then res := res || jsonb_build_object('ERROR_post_' || k, sqlerrm); end if; end;
  end loop;
  foreach k in array array['var_blank', 'var_two', 'item', 'known_staff', 'low_conf', 'not_stock'] loop
    res := res || jsonb_build_object('same_as_before_' || k, pg_temp.base(pre->k) = pg_temp.base(post->k));
    if pg_temp.base(pre->k) <> pg_temp.base(post->k) then res := res || jsonb_build_object('DIFF_' || k, jsonb_build_object('pre', pg_temp.base(pre->k), 'post', pg_temp.base(post->k))); end if;
  end loop;
  res := res || jsonb_build_object('var_blank_after', post->'var_blank'->'result'->'blank_original', 'var_blank_note', post->'var_blank'->'note',
    'var_blank_calls', (select jsonb_agg(jsonb_build_object('m', c->>'m', 'p', c->>'p', 'id', c->'b'->'object'->>'id')) from jsonb_array_elements(post->'var_blank'->'calls') c),
    'var_two_after', post->'var_two'->'result'->'blank_original', 'item_after', post->'item'->'result'->'blank_original',
    'known_staff_after', jsonb_build_object('status', post->'known_staff'->>'status', 'note', post->'known_staff'->>'note'),
    'low_conf_after', post->'low_conf'->>'status', 'not_stock_after', post->'not_stock'->>'status');

  -- 4. failed rename: Square refuses (400) or the connection drops: the new product stays
  foreach k in array array['fail', 'raise'] loop
    begin
      insert into sq_cfg values ('rename', k);
      x := pg_temp.run_case('var_blank');
      res := res || jsonb_build_object('rename_' || k, jsonb_build_object('status', x->>'status', 'note', x->>'note', 'blank_original', x->'result'->'blank_original',
        'variation', x->'result'->>'variation_name', 'price', x->'result'->>'price', 'sku', x->'result'->>'sku', 'stock', x->'stock', 'sales_map', x->'sales_map',
        'original_still_blank', (select obj->'item_variation_data'->>'name' from sq_objs where id = '2SFRXPKYLLLA3IWG5TSFA564') = ''));
      raise exception 'case_done';
    exception when others then if sqlerrm <> 'case_done' then res := res || jsonb_build_object('ERROR_rename_' || k, sqlerrm); end if; end;
  end loop;

  -- 5. Josh confirms "already in Square" on a line staff called new (josh_match): matched, pack = staff count
  begin
    x := pg_temp.run_case('known_staff', '{"input": {"josh_match": true}}');
    res := res || jsonb_build_object('josh_match', jsonb_build_object('apply', x->'apply', 'status', x->>'status', 'map', x->'map', 'calls', jsonb_array_length(x->'calls')));
    raise exception 'case_done';
  exception when others then if sqlerrm <> 'case_done' then res := res || jsonb_build_object('ERROR_josh_match', sqlerrm); end if; end;

  -- 6. Josh's typed price approves a low-confidence plan (unchanged rule)
  begin
    x := pg_temp.run_case('low_conf', '{"josh_price": 5.5}');
    res := res || jsonb_build_object('low_conf_with_price', jsonb_build_object('status', x->>'status', 'price', x->'result'->>'price'));
    raise exception 'case_done';
  exception when others then if sqlerrm <> 'case_done' then res := res || jsonb_build_object('ERROR_low_conf_price', sqlerrm); end if; end;

  -- 7. guarded double tap on the price (v9 josh_price route): the second tap finds nothing to update
  begin
    x := pg_temp.run_case('low_conf');
    update new_stock_lines set josh_price = 5.5, status = 'pending' where id = (x->>'line_id')::bigint and status = 'needs_josh';
    get diagnostics n = row_count;
    perform new_stock_apply((x->>'line_id')::bigint, false);
    perform new_stock_wire((x->>'line_id')::bigint);
    update new_stock_lines set josh_price = 5.5, status = 'pending' where id = (x->>'line_id')::bigint and status = 'needs_josh';
    get diagnostics k = row_count;
    res := res || jsonb_build_object('guarded_double_tap', jsonb_build_object('first_tap_rows', n, 'second_tap_rows', k::int,
      'square_creates', (select count(*) from sq_calls where (body->'object'->>'id') like '#%'),
      'final', (select status from new_stock_lines where id = (x->>'line_id')::bigint)));
    raise exception 'case_done';
  exception when others then if sqlerrm <> 'case_done' then res := res || jsonb_build_object('ERROR_guarded_double_tap', sqlerrm); end if; end;

  -- 8. rollback scripts: 20270112 puts both functions back byte for byte
  execute $rb$__ROLLBACK_0110__$rb$;
  res := res || jsonb_build_object('rollback_0110', jsonb_build_object(
    'apply_same', md5(pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure)) = md_apply0,
    'wire_same', md5(pg_get_functiondef('public.new_stock_wire(bigint)'::regprocedure)) = md_wire0,
    'name_blank_gone', to_regprocedure('public.new_stock_name_blank(bigint)') is null));
  -- 20270111 rollback, then 20270111 again: back to exactly what is live now
  execute $rb9$__ROLLBACK_0109__$rb9$;
  res := res || jsonb_build_object('rollback_0109', jsonb_build_object(
    'candidates_without_brand_tiles', strpos(pg_get_functiondef('public.new_stock_candidates(text,text)'::regprocedure), 'brand_tiles') = 0,
    'apply_without_guards', strpos(pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure), 'known_unlinked') = 0
        and strpos(pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure), 'barcode_exists') = 0));
  execute $m9$__MIGRATION_0109__$m9$;
  res := res || jsonb_build_object('reapply_0109_matches_live', jsonb_build_object(
    'apply', md5(pg_get_functiondef('public.new_stock_apply(bigint,boolean)'::regprocedure)) = md_apply0,
    'candidates', md5(pg_get_functiondef('public.new_stock_candidates(text,text)'::regprocedure)) = md_cand0));

  raise exception 'SETUP_REPLY_TEST %', res::text;
end $t$;
