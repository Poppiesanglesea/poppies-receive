-- claim_photos (5 Dec 2026): staff can add one photo when they report a short or damaged delivery line, and Josh sees it
-- on the claim. Optional for both kinds.
--  * supplier_claims.photo_path: claims/<op_id>.jpg in the PRIVATE Storage bucket claim-photos (no public URL, no storage
--    policies, so only service_role, i.e. the delivery-app Edge function, can read or write it). The Edge uploads the photo
--    first at a path fixed by the report's op_id, so a retry finds it already there, then calls claim_report with the path.
--    Replies carry short-lived signed links made by the Edge, never the storage path.
--  * claim_report gains p_photo_path (default null). A report without a photo builds the same op body as before, so the old
--    Edge (v32/v33) keeps working unchanged until the new one is deployed.
--  * claim_json adds photo_path (the Edge turns it into a signed link and drops the path).
-- Nothing here orders, emails a supplier or changes Square, stock, prices or invoices.
-- Tests: db/tests/run_claim_photos_local.sh (disposable PostgreSQL 16+; never production).
-- Rollback: db/rollback/20261212_claim_photos_rollback.sql
do $rerun$ begin
  if to_regclass('public.supplier_claims') is null then
    raise exception 'claim_photos refused: supplier_claims is missing (20261205_shift_claims_bread first)';
  end if;
  if to_regprocedure('public.claim_report(uuid,text,integer,text,numeric,numeric,text,text,boolean,timestamptz,text)') is not null then
    raise exception 'claim_photos refused: already applied. Roll it back first to re-apply.';
  end if;
  if to_regprocedure('public.claim_report(uuid,text,integer,text,numeric,numeric,text,text,boolean,timestamptz)') is null then
    raise exception 'claim_photos refused: claim_report is not the 20261205 version';
  end if;
end $rerun$;

-- 1. column ----------------------------------------------------------------------------------------------------------
-- kept by the rollback, so a re-apply finds it already there
alter table public.supplier_claims add column if not exists photo_path text
  check (photo_path is null or photo_path ~ '^claims/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$');

-- 2. claim_json: + photo_path ----------------------------------------------------------------------------------------
create or replace function public.claim_json(p_id bigint, p_owner boolean default false) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('id', c.id, 'source_id', c.source_id, 'line_no', c.line_no, 'supplier', c.supplier,
           'invoice_number', c.invoice_number, 'invoice_date', c.invoice_date, 'department', c.department,
           'description', c.description, 'unit', c.unit, 'invoiced_qty', c.invoiced_qty, 'kind', c.kind,
           'qty_received', c.qty_received, 'qty_affected', c.qty_affected, 'report_note', c.report_note,
           'reported_by', c.reported_by, 'reported_at', c.reported_at, 'status', c.status,
           'closed_evidence', c.closed_evidence, 'closed_by', c.closed_by, 'closed_at', c.closed_at, 'photo_path', c.photo_path,
           'events', coalesce((select jsonb_agg(jsonb_build_object('action', e.action, 'to_status', e.to_status,
                                 'note', e.note, 'by', e.by_name, 'at', e.at) order by e.id)
                                from supplier_claim_events e where e.claim_id = c.id), '[]'::jsonb))
         || case when p_owner then jsonb_build_object('unit_price_ex_gst', l.unit_price_ex_gst,
              'affected_value_ex_gst', round(l.unit_price_ex_gst * c.qty_affected, 2)) else '{}'::jsonb end
    from supplier_claims c join invoice_lines l on l.id = c.invoice_line_id
   where c.id = p_id
$$;

-- 3. claim_report: + p_photo_path (must be claims/<this op_id>.jpg) --------------------------------------------------
drop function public.claim_report(uuid, text, integer, text, numeric, numeric, text, text, boolean, timestamptz);
create or replace function public.claim_report(p_op_id uuid, p_source_id text, p_line_no int, p_kind text,
  p_qty_received numeric, p_qty_affected numeric, p_note text, p_by text, p_owner boolean default false,
  p_now timestamptz default now(), p_photo_path text default null) returns jsonb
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
              'qty_received', p_qty_received, 'qty_affected', p_qty_affected, 'note', v_note, 'by', v_by)
            -- a report with no photo keeps the exact op body it had before photos, so its retries still replay
            || case when p_photo_path is null then '{}'::jsonb else jsonb_build_object('photo', p_photo_path) end;
  if p_photo_path is not null and p_photo_path <> 'claims/' || p_op_id::text || '.jpg' then
    return claim_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'The photo does not belong to this report.'));
  end if;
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
                               description, unit, invoiced_qty, kind, qty_received, qty_affected, report_note, reported_by, reported_at, photo_path)
  values (l.id, l.source_id, l.line_no, l.supplier, l.invoice_number, l.invoice_date, l.department,
          coalesce(nullif(btrim(l.description), ''), 'Line ' || l.line_no), l.unit, l.qty, p_kind, p_qty_received,
          p_qty_affected, v_note, v_by, p_now, p_photo_path)
  returning id into v_id;
  insert into supplier_claim_events (claim_id, action, to_status, note, by_name, at) values (v_id, 'report', 'reported', v_note, v_by, p_now);
  v_res := claim_reply(200, jsonb_build_object('ok', true, 'claim', claim_json(v_id, p_owner)));
  insert into supplier_claim_ops (op_id, claim_id, op_body, result) values (p_op_id, v_id, v_body, v_res);
  return v_res;
end $$;

-- 4. photo bucket: private, JPEG up to 2 MB (same as shift-note-photos) ----------------------------------------------
do $b$ begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('claim-photos', 'claim-photos', false, 2097152, array['image/jpeg'])
    on conflict (id) do nothing;
  end if;
end $b$;

-- 5. privileges: service_role only -----------------------------------------------------------------------------------
do $g$
declare f text;
begin
  foreach f in array array['public.claim_json(bigint,boolean)', 'public.claim_report(uuid,text,integer,text,numeric,numeric,text,text,boolean,timestamptz,text)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $g$;
