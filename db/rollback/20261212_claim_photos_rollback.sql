-- Rollback of 20261212_claim_photos: puts back the 20261205 claim_report and claim_json (no photos).
-- supplier_claims.photo_path and the private bucket claim-photos are KEPT (nullable column; photos stay private), so no
-- report or photo is lost; 20261212 can be re-applied after this.
do $rr$ begin
  if to_regprocedure('public.claim_report(uuid,text,integer,text,numeric,numeric,text,text,boolean,timestamptz,text)') is null then
    raise exception 'claim_photos rollback refused: 20261212 is not applied';
  end if;
end $rr$;
drop function public.claim_report(uuid, text, integer, text, numeric, numeric, text, text, boolean, timestamptz, text);
create or replace function public.claim_json(p_id bigint, p_owner boolean default false) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('id', c.id, 'source_id', c.source_id, 'line_no', c.line_no, 'supplier', c.supplier,
           'invoice_number', c.invoice_number, 'invoice_date', c.invoice_date, 'department', c.department,
           'description', c.description, 'unit', c.unit, 'invoiced_qty', c.invoiced_qty, 'kind', c.kind,
           'qty_received', c.qty_received, 'qty_affected', c.qty_affected, 'report_note', c.report_note,
           'reported_by', c.reported_by, 'reported_at', c.reported_at, 'status', c.status,
           'closed_evidence', c.closed_evidence, 'closed_by', c.closed_by, 'closed_at', c.closed_at,
           'events', coalesce((select jsonb_agg(jsonb_build_object('action', e.action, 'to_status', e.to_status,
                                 'note', e.note, 'by', e.by_name, 'at', e.at) order by e.id)
                                from supplier_claim_events e where e.claim_id = c.id), '[]'::jsonb))
         || case when p_owner then jsonb_build_object('unit_price_ex_gst', l.unit_price_ex_gst,
              'affected_value_ex_gst', round(l.unit_price_ex_gst * c.qty_affected, 2)) else '{}'::jsonb end
    from supplier_claims c join invoice_lines l on l.id = c.invoice_line_id
   where c.id = p_id
$$;

create or replace function public.claim_report(p_op_id uuid, p_source_id text, p_line_no int, p_kind text,
  p_qty_received numeric, p_qty_affected numeric, p_note text, p_by text, p_owner boolean default false,
  p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_note text := nullif(left(btrim(coalesce(p_note, '')), 300), '');
  v_body jsonb; o record; l record; v_id bigint; v_res jsonb; v_existing bigint;
  bad constant text := 'invalid';
begin
  if p_op_id is null then return claim_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Missing op_id.')); end if;
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return claim_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Pick your name first.'));
  end if;
  v_body := jsonb_build_object('action', 'report', 'source_id', p_source_id, 'line_no', p_line_no, 'kind', p_kind,
              'qty_received', p_qty_received, 'qty_affected', p_qty_affected, 'note', v_note, 'by', v_by);
  -- one call per op_id at a time, so a retry racing its original replays instead of reporting twice
  perform pg_advisory_xact_lock(hashtext('supplier_claim_op:' || p_op_id::text));
  select * into o from supplier_claim_ops where op_id = p_op_id;
  if found then
    if o.op_body = v_body then return jsonb_set(o.result, '{body,replayed}', 'true'); end if;
    return claim_reply(409, jsonb_build_object('ok', false, 'code', 'op_conflict', 'error', 'This was already sent with different details.'));
  end if;
  if not (claim_pilot(p_now)->>'open')::boolean then
    return claim_reply(409, jsonb_build_object('ok', false, 'code', 'pilot_closed',
      'error', 'Short and damaged claims can be reported from 5 to 18 December. Claims already reported are still listed.'));
  end if;
  if p_kind is null or p_kind not in ('short', 'damaged') then
    return claim_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Pick short or damaged.'));
  end if;
  select * into l from invoice_lines where source_id = p_source_id and line_no = p_line_no;
  if not found then return claim_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'That invoice line was not found.')); end if;
  if coalesce(l.qty, 0) <= 0 then
    return claim_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'This line has no quantity to claim against.'));
  end if;
  if p_qty_received is null or p_qty_received < 0 or p_qty_received > l.qty then
    return claim_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', format('Enter how many arrived: 0 to %s.', trim_scale(l.qty))));
  end if;
  if p_kind = 'short' and p_qty_received >= l.qty then
    return claim_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', format('Short means fewer than %s arrived.', trim_scale(l.qty))));
  end if;
  if p_qty_affected is null or p_qty_affected <= 0
     or (p_kind = 'short' and p_qty_affected > l.qty - p_qty_received)
     or (p_kind = 'damaged' and p_qty_affected > p_qty_received) then
    return claim_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error',
      case when p_kind = 'short' then format('Missing can be 1 to %s.', trim_scale(l.qty - p_qty_received))
           else format('Damaged can be 1 to %s (no more than arrived).', trim_scale(p_qty_received)) end));
  end if;
  select id into v_existing from supplier_claims where invoice_line_id = l.id and kind = p_kind and status <> 'closed' for update;
  if found then
    v_res := claim_reply(409, jsonb_build_object('ok', false, 'code', 'already_reported',
               'error', 'This line is already reported as ' || p_kind || '. Add a note to that claim instead.',
               'claim', claim_json(v_existing, p_owner)));
    insert into supplier_claim_ops (op_id, claim_id, op_body, result) values (p_op_id, v_existing, v_body, v_res);
    return v_res;
  end if;
  insert into supplier_claims (invoice_line_id, source_id, line_no, supplier, invoice_number, invoice_date, department,
                               description, unit, invoiced_qty, kind, qty_received, qty_affected, report_note, reported_by, reported_at)
  values (l.id, l.source_id, l.line_no, l.supplier, l.invoice_number, l.invoice_date, l.department,
          coalesce(nullif(btrim(l.description), ''), 'Line ' || l.line_no), l.unit, l.qty, p_kind, p_qty_received,
          p_qty_affected, v_note, v_by, p_now)
  returning id into v_id;
  insert into supplier_claim_events (claim_id, action, to_status, note, by_name, at) values (v_id, 'report', 'reported', v_note, v_by, p_now);
  v_res := claim_reply(200, jsonb_build_object('ok', true, 'claim', claim_json(v_id, p_owner)));
  insert into supplier_claim_ops (op_id, claim_id, op_body, result) values (p_op_id, v_id, v_body, v_res);
  return v_res;
end $$;

do $g$
declare f text;
begin
  foreach f in array array['public.claim_json(bigint,boolean)', 'public.claim_report(uuid,text,integer,text,numeric,numeric,text,text,boolean,timestamptz)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $g$;
