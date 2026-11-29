-- retail_lines_03 — sibling group serialisation for retail answers, 29 Nov 2026.
-- STATUS: STAGED, NOT APPLIED (branch for review). Follow-up to Codex's review of live retail_lines_02.
--
-- What it fixes in delivery_retail_answer (the only function this replaces):
--  1. new/new: 02 only checked siblings for "existing" answers. Two "new" answers on distinct lines with the identical
--     description and canonical supplier could each create a receipt (two set-ups, two Square products). A "new" is now
--     refused (409 sibling_in_setup) while any sibling has a "new" answer whose receipt is not cancelled.
--  2. lock order: each caller locked its own row, then its siblings, so two answers on sibling lines could deadlock.
--     Every answer now takes one advisory lock per sibling group first, then locks this row + the group's open rows in
--     id order. Replay (same op_id + same request -> stored response), op_conflict, already_answered, validation, soft
--     checks and the "existing" booking (map_unmatched with its savepoint) are unchanged; only their order relative to
--     the group lock moved. New response code line_changed (409) if the line's supplier/description changed while waiting.
-- Not changed: new_stock_apply, the photo flow, set-up mode (new_stock_mode stays as it is: dry_run on live).
-- Mutations on apply: one function backup (label 'pre-retail-lines-03-2026-11-29') and one function replacement.
-- No change to tables, stock, invoices, prices, mappings or Square. Run as ONE transaction.
-- Rollback: db/rollback/20261129_retail_lines_03_group_lock_rollback.sql (run before the 02 rollback).
-- Tests (isolated database, never production): db/tests/run_retail_lines_local.sh

-- guard: replace only the exact definition retail_lines_02 deployed (fingerprint of body, result, security, settings;
-- version-independent; read from production 29 Nov 2026).
do $guard$
declare fp text;
begin
  select md5(p.prosrc || '|' || pg_get_function_result(p.oid) || '|' || p.prosecdef::text || '|' || coalesce(array_to_string(p.proconfig, ','), ''))
    into fp from pg_proc p where p.oid = to_regprocedure('public.delivery_retail_answer(bigint,text,jsonb,uuid,text)');
  if fp is null then raise exception 'retail_lines_03 refused: delivery_retail_answer does not exist (retail_lines_01/02 not applied)'; end if;
  if fp <> '92eb660deac7a00693d344d19c3a32d6' then
    raise exception 'retail_lines_03 refused: delivery_retail_answer is not the retail_lines_02 definition (fingerprint %)', fp;
  end if;
  if exists (select 1 from public.function_backup where label = 'pre-retail-lines-03-2026-11-29') then
    raise exception 'retail_lines_03 refused: its backup label already exists';
  end if;
end $guard$;

insert into public.function_backup (label, fn_name, signature, definition)
select 'pre-retail-lines-03-2026-11-29', p.proname, p.oid::regprocedure::text, pg_get_functiondef(p.oid)
  from pg_proc p where p.oid = 'public.delivery_retail_answer(bigint,text,jsonb,uuid,text)'::regprocedure;

create or replace function public.delivery_retail_answer(p_unmatched_id bigint, p_action text, p_body jsonb, p_op_id uuid, p_by text)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions', 'pg_temp' as $$
declare
  u ingest_unmatched; a delivery_retail_answers; op delivery_retail_ops; p processed_invoices; s stock_items;
  v_body jsonb := coalesce(p_body, '{}'::jsonb) - 'op_id' - 'by';
  v_hash text; v_by text := btrim(coalesce(p_by, '')); v_units int; v_confirm text[]; v_checks jsonb := '[]'; v_soft text[] := '{}';
  v_printed int; v_facts jsonb; v_cost numeric; v_shelf_ex numeric; v_barcode text; v_carton text; v_hit text;
  v_item bigint; v_map jsonb; v_receipt uuid; v_resp jsonb; v_line jsonb; v_name text; v_note text; v_reason text;
  v_mode text := case when (select value from app_config where key = 'new_stock_mode') = 'live' then 'live' else 'dry_run' end;
  v_group text;
begin
  if p_op_id is null then return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Missing op_id.')); end if;
  if p_action not in ('existing', 'new', 'josh') then return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Unknown action.')); end if;
  v_hash := md5(p_action || ':' || p_unmatched_id || ':' || v_by || ':' || v_body::text);

  -- serialise the whole sibling group (retail-lines-03, 29 Nov 2026). Siblings = lines with the same canonical supplier
  -- and the identical description (what map_unmatched books together). Every answer takes ONE transaction-scoped advisory
  -- lock for its group BEFORE any row lock, then locks this row and the group's open rows in id order. Two answers on
  -- sibling lines therefore run one after the other: no deadlock (each used to lock its own row, then wait for the
  -- other's), and the sibling checks below always see the other answer once it has committed.
  select * into u from ingest_unmatched where id = p_unmatched_id;
  if found then
    v_group := coalesce(canonical_supplier(u.supplier), '') || '|' || coalesce(u.description, '');
    perform pg_advisory_xact_lock(hashtextextended('delivery-retail-group|' || v_group, 0));
    perform 1 from ingest_unmatched x
     where x.id = u.id
        or (x.resolved_at is null and x.description = u.description and canonical_supplier(x.supplier) = canonical_supplier(u.supplier))
     order by x.id for update;
    select * into u from ingest_unmatched where id = p_unmatched_id;
    if coalesce(canonical_supplier(u.supplier), '') || '|' || coalesce(u.description, '') is distinct from v_group then
      return jsonb_build_object('http', 409, 'body', jsonb_build_object('ok', false, 'code', 'line_changed',
        'error', 'This line changed while it was being saved. Open it again.', 'line', delivery_retail_line_json(p_unmatched_id)));
    end if;
  end if;
  if u.id is null or not delivery_retail_line_ok(p_unmatched_id) then
    return jsonb_build_object('http', 404, 'body', jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'This line is not a retail waiting line.'));
  end if;

  -- op replay / conflict (a different line's op_id is a conflict too)
  select * into op from delivery_retail_ops where op_id = p_op_id;
  if found then
    if op.request_hash = v_hash then
      return jsonb_build_object('http', 200, 'body', op.response || jsonb_build_object('replayed', true, 'line', delivery_retail_line_json(p_unmatched_id)));
    end if;
    return jsonb_build_object('http', 409, 'body', jsonb_build_object('ok', false, 'code', 'op_conflict',
      'error', 'This action was already sent with different details.', 'line', delivery_retail_line_json(p_unmatched_id)));
  end if;

  select * into a from delivery_retail_answers where unmatched_id = p_unmatched_id;
  if found or u.resolved_at is not null then
    return jsonb_build_object('http', 409, 'body', jsonb_build_object('ok', false, 'code', 'already_answered',
      'error', 'Someone has already dealt with this line.', 'line', delivery_retail_line_json(p_unmatched_id)));
  end if;

  -- common validation
  if v_by = '' or not (v_by = any (select btrim(x) from regexp_split_to_table(coalesce((select value from app_config where key = 'delivery_staff_names'), ''), ',') x)) then
    return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  begin
    v_confirm := coalesce((select array_agg(x) from jsonb_array_elements_text(coalesce(v_body->'confirm', '[]')) x), '{}');
  exception when others then
    return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'confirm must be a list.'));
  end;
  select * into p from processed_invoices where 'invoice:' || source_id = u.source_tag;

  if p_action = 'josh' then
    v_reason := btrim(coalesce(v_body->>'reason', ''));
    if length(v_reason) not between 1 and 300 then
      return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Say in a few words what Josh needs to know.'));
    end if;
    insert into delivery_retail_answers (unmatched_id, action, by_name, reason, op_id) values (u.id, 'josh', v_by, v_reason, p_op_id);
    insert into engine_runs (steps_ok, steps_failed, notes)
    values (1, 0, left(format('DELIVERY-APP retail line to Josh by %s: %s (%s)', v_by, u.description, v_reason), 500));

  else
    -- units: sellable units in ONE invoice unit
    if jsonb_typeof(v_body->'units') is distinct from 'number' or (v_body->>'units')::numeric <> trunc((v_body->>'units')::numeric)
       or (v_body->>'units')::numeric not between 1 and 500 then
      return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Enter how many you can sell from one invoice unit (1 to 500).'));
    end if;
    v_units := (v_body->>'units')::int;
    v_printed := delivery_retail_printed_pack(u.description);
    if v_printed is not null and v_units <> v_printed then
      v_soft := array_append(v_soft, 'printed_pack_differs');
      v_checks := v_checks || jsonb_build_object('code', 'printed_pack_differs', 'soft', true,
        'message', format('The invoice shows %s in each, you entered %s. Count one carton again.', v_printed, v_units));
    end if;
    v_carton := nullif(regexp_replace(coalesce(u.sku, ''), '\D', '', 'g'), '');

    if p_action = 'existing' then
      -- a whole positive number only: a fraction would make the ::bigint cast raise, which the app reports as "uncertain"
      -- and asks staff to retry forever (28 Nov review)
      if jsonb_typeof(v_body->'stock_item_id') is distinct from 'number'
         or (v_body->>'stock_item_id')::numeric <> trunc((v_body->>'stock_item_id')::numeric)
         or (v_body->>'stock_item_id')::numeric < 1 then
        return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick the product.'));
      end if;
      v_item := (v_body->>'stock_item_id')::bigint;
      if not delivery_retail_item_eligible(u.id, v_item) then
        return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'not_eligible',
          'error', 'That product can''t be used for this supplier or department. Search again or choose "It''s a new product".'));
      end if;
      select * into s from stock_items where id = v_item;
      v_facts := delivery_retail_facts(u.id, v_item);
      if (v_facts->>'last_count') is not null and abs(v_units - (v_facts->>'last_count')::numeric) > 0.5 * (v_facts->>'last_count')::numeric then
        v_soft := array_append(v_soft, 'count_differs');
        v_checks := v_checks || jsonb_build_object('code', 'count_differs', 'soft', true,
          'message', format('Last time this supplier''s carton had %s. You entered %s.', (v_facts->>'last_count')::numeric, v_units));
      end if;
      if u.unit_price is not null then
        v_cost := u.unit_price / v_units;
        v_shelf_ex := (v_facts->>'shelf_price')::numeric / case when coalesce((v_facts->>'taxable')::boolean, true) then 1.1 else 1 end;
        if v_shelf_ex > 0 and v_cost >= v_shelf_ex then
          v_soft := array_append(v_soft, 'cost_above_shelf');
          v_checks := v_checks || jsonb_build_object('code', 'cost_above_shelf', 'soft', true,
            'message', format('That makes each one cost $%s, more than its shelf price. Is it really %s per carton?', round(v_cost, 2), v_units));
        elsif (v_facts->>'unit_cost_ex')::numeric > 0 and (v_cost < 0.5 * (v_facts->>'unit_cost_ex')::numeric or v_cost > 2 * (v_facts->>'unit_cost_ex')::numeric) then
          v_soft := array_append(v_soft, 'cost_differs');
          v_checks := v_checks || jsonb_build_object('code', 'cost_differs', 'soft', true,
            'message', format('That makes each one cost $%s; last time it was $%s. Check the count and the product.', round(v_cost, 2), round((v_facts->>'unit_cost_ex')::numeric, 2)));
        end if;
      end if;
    else -- new
      -- retail-lines-03: a "new" for a line whose sibling already has a "new" answer would create a second receipt and a
      -- second Square product for the same thing. Refuse while that sibling's receipt is not cancelled (whether its set-up
      -- is still running or already finished: once it is in Square, this line is "something we already sell").
      if exists (select 1 from ingest_unmatched x join delivery_retail_answers ra on ra.unmatched_id = x.id
                   left join delivery_receipts r on r.id = ra.receipt_id
                  where x.id <> u.id and x.description = u.description
                    and canonical_supplier(x.supplier) = canonical_supplier(u.supplier)
                    and ra.action = 'new' and coalesce(r.status, '') <> 'cancelled') then
        return jsonb_build_object('http', 409, 'body', jsonb_build_object('ok', false, 'code', 'sibling_in_setup',
          'error', 'The same product on another delivery has already been sent for set-up as a new product. Once it is in Square, match this line to it ("It''s something we already sell"), or send this line to Josh.',
          'line', delivery_retail_line_json(p_unmatched_id)));
      end if;
      v_barcode := nullif(regexp_replace(coalesce(v_body->>'barcode', ''), '\s', '', 'g'), '');
      v_name := nullif(btrim(coalesce(v_body->>'name', '')), '');
      v_note := nullif(btrim(coalesce(v_body->>'note', '')), '');
      if length(coalesce(v_name, '')) > 120 or length(coalesce(v_note, '')) > 300 then
        return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Name or note is too long.'));
      end if;
      if v_barcode is not null then
        if not delivery_gtin_ok(v_barcode) then
          return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'barcode_invalid', 'error', 'That barcode didn''t scan properly. Scan it again.'));
        end if;
        if (v_carton is not null and lpad(v_barcode, 14, '0') = lpad(v_carton, 14, '0')) or v_barcode ~ '^[1-9][0-9]{13}$' then  -- 1-8 trade units, 9 variable-measure (28 Nov review)
          return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'carton_barcode',
            'error', 'That is the carton''s barcode. Scan the barcode on one item you would sell.'));
        end if;
        select vi.item_name || case when coalesce(nullif(btrim(vi.variation_name), ''), 'Regular') <> 'Regular' then ' – ' || vi.variation_name else '' end
          into v_hit from square_variation_identity vi
         where lpad(vi.upc, 14, '0') = lpad(v_barcode, 14, '0') and vi.is_archived is not true limit 1;
        if v_hit is not null then
          return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'barcode_known',
            'error', format('That barcode is already "%s". Choose "It''s something we already sell".', v_hit), 'product', v_hit));
        end if;
      elsif canonical_department(u.department) = 'Grocer' and not (coalesce(v_body->'no_barcode' = 'true'::jsonb, false) and v_note is not null) then
        return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'barcode_required',
          'error', 'Scan the barcode on one item. If it has none, tick "No barcode" and say why.'));
      end if;
    end if;

    -- soft checks: each must be confirmed
    if exists (select 1 from unnest(v_soft) c where not (c = any (v_confirm))) then
      return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'needs_confirm',
        'error', 'Check this before saving.', 'checks', v_checks));
    end if;

    if p_action = 'existing' then
      -- Siblings (28 Nov 2026 review): map_unmatched also books every other open line of this supplier with the identical
      -- description, on any invoice. Lock them (id order), and refuse while any of them already has a 'new' answer: booking
      -- it here would attach that line to this product while its own set-up may still create a separate Square product.
      perform 1 from ingest_unmatched x
       where x.id <> u.id and x.resolved_at is null and x.description = u.description
         and canonical_supplier(x.supplier) = canonical_supplier(u.supplier)
       order by x.id for update;
      if exists (select 1 from ingest_unmatched x join delivery_retail_answers ra on ra.unmatched_id = x.id
                  where x.id <> u.id and x.resolved_at is null and x.description = u.description
                    and canonical_supplier(x.supplier) = canonical_supplier(u.supplier) and ra.action = 'new') then
        return jsonb_build_object('http', 409, 'body', jsonb_build_object('ok', false, 'code', 'sibling_in_setup',
          'error', 'The same product on another delivery is already being set up as a new product. Wait until it is in Square, then match this line to it, or send this line to Josh.',
          'line', delivery_retail_line_json(p_unmatched_id)));
      end if;
      begin  -- savepoint: the mapping is undone if this line does not book
        v_map := map_unmatched(u.id, v_item, v_units * coalesce(nullif(s.grams_per_count_unit, 0), 1), null, null, false, null);
        if coalesce(v_map->>'status', '') <> 'mapped' or not exists (select 1 from ingest_unmatched x where x.id = u.id and x.resolved_at is not null) then
          raise exception 'retail-line-not-booked';
        end if;
      exception when others then
        return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'booking_failed',
          'error', 'It couldn''t be booked. Nothing was changed. Send it to Josh.', 'detail', coalesce(v_map, jsonb_build_object('error', sqlerrm))));
      end;
      insert into delivery_retail_answers (unmatched_id, action, by_name, units, stock_item_id, confirmed, result, op_id)
      values (u.id, 'existing', v_by, v_units, v_item, coalesce((select array_agg(c) from unnest(v_soft) c), '{}'), v_map, p_op_id);
      insert into engine_runs (steps_ok, steps_failed, notes)
      values (1, 0, left(format('DELIVERY-APP retail line matched by %s: %s -> %s, %s per invoice unit; booked %s',
                                v_by, u.description, s.name, v_units, v_map->>'lines_booked_with_stock'), 500));
    else
      v_receipt := p_op_id;  -- deterministic: one receipt per op
      insert into delivery_receipts (id, source_id, supplier, department, status, origin, photo_paths, submitted_at, setup_status,
                                     staff_edits, submitted_lines, confirmed_payload)
      values (v_receipt, 'retail-line:' || u.id, canonical_supplier(u.supplier), canonical_department(u.department), 'submitted', 'invoice_line',
              '{}', now(), 'pending',
              jsonb_build_object('invoice_number', p.invoice_number, 'invoice_date', coalesce(u.invoice_date, p.invoice_date),
                                 'origin', 'invoice_line', 'unmatched_id', u.id, 'by', v_by),
              jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
                'description', coalesce(v_name, regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '')),
                'invoice_description', regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', ''),
                'qty', u.qty, 'unit', u.unit, 'unit_price', u.unit_price, 'source', 'invoice',
                'barcode', v_barcode, 'carton_code', v_carton,
                'staff_units_per_invoice_unit', v_units, 'invoice_unit_cost_ex', u.unit_price, 'planned_in_mode', v_mode,
                'note', trim(both ' ' from concat_ws(' ', format('Staff counted %s sellable units per invoice unit (unit_price is ex GST per invoice unit).', v_units),
                                                       case when v_carton is not null then 'The code on the invoice line is the carton code, not the shelf barcode.' end,
                                                       case when coalesce(v_body->'no_barcode' = 'true'::jsonb, false) then 'Item has no barcode.' end, v_note))))),
              jsonb_build_object('origin', 'invoice_line', 'op_id', p_op_id));
      insert into delivery_retail_answers (unmatched_id, action, by_name, units, barcode, no_barcode, name, note, confirmed, receipt_id, setup_mode, op_id)
      values (u.id, 'new', v_by, v_units, v_barcode, coalesce(v_body->'no_barcode' = 'true'::jsonb, false), v_name, v_note,
              coalesce((select array_agg(c) from unnest(v_soft) c), '{}'), v_receipt, v_mode, p_op_id);
      insert into engine_runs (steps_ok, steps_failed, notes)
      values (1, 0, left(format('NEW-STOCK-APP submitted source=retail-line:%s supplier=%s dept=%s lines=1 (from invoice line, by %s)',
                                u.id, canonical_supplier(u.supplier), canonical_department(u.department), v_by), 500));
    end if;
  end if;

  v_line := delivery_retail_line_json(u.id, false);
  v_resp := jsonb_build_object('ok', true, 'status', v_line->>'status', 'receipt_id', v_receipt);
  insert into delivery_retail_ops (op_id, unmatched_id, action, request_hash, response) values (p_op_id, u.id, p_action, v_hash, v_resp);
  return jsonb_build_object('http', 200, 'body', v_resp || jsonb_build_object('line', v_line));
end $$;

revoke all on function public.delivery_retail_answer(bigint, text, jsonb, uuid, text) from public, anon, authenticated;
grant execute on function public.delivery_retail_answer(bigint, text, jsonb, uuid, text) to service_role;
