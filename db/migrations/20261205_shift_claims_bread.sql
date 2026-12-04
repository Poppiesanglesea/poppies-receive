-- shift_claims_bread — staff "This shift" handover, short/damaged supplier claims (pilot), owner bread order helper.
-- 5 Dec 2026. STATUS: STAGED, NOT APPLIED. Codex applies it after review (Josh's yes recorded in the PR).
-- Handover: docs/handover-2026-12-05-shift-claims-bread.md
-- Tests: db/tests/run_shift_claims_bread_local.sh (disposable PostgreSQL 16+; never production).
--
-- Never places an order, emails a supplier, changes Square, stock, prices, invoices or the ledger.
--
-- What it does
--  * shift_handover(p_now): read-only. What is still to do and what was done today (Melbourne), built from live rows:
--    open count jobs, counts saved today, open shelf-tag jobs, new products set up since yesterday ("print the label"),
--    Running low requests on order / not yet ordered / arrived today, open supplier claims. Staff type nothing.
--  * supplier_claims (+ supplier_claim_events audit, supplier_claim_ops op_id replay): a short or damaged claim
--    against one real invoice line (invoice_lines source_id + line_no). Staff and Josh report; anyone adds an evidence
--    note; only Josh marks replacement due / credit received and closes, and closing needs an evidence note.
--    Reporting is open 5-18 Dec 2026 (Melbourne dates; pilot); listing, notes and status changes keep working after.
--    Writes touch only these three tables: no stock_ledger, invoice, Xero or Square posting.
--  * bread_order_helper(p_supplier, p_weekday, p_today, p_weeks): read-only purchase history for one delivery weekday.
--    Delivery date = the date staff photographed the docket when that photo is linked to the invoice
--    (delivery_receipts.pdf_source_id); otherwise the invoice date, disclosed per delivery. Future-dated invoices,
--    non-invoice lines, fees (Delivery, freight) and non-bread lines (gingerbread, biscuits, cookies, cakes, brownies)
--    are left out and listed. Products are kept apart by their invoiced name, so pack sizes stay separate; only
--    spacing and dashes are normalised. Holiday review flags fixed-date public holidays within 3 days.
--  * All functions SECURITY DEFINER, service_role only (like the delivery_* and order_* functions).
-- Mutations on apply: three new empty tables, their indexes, eight functions. No existing table, row or function changes.
-- Rollback: db/rollback/20261205_shift_claims_bread_rollback.sql

do $rerun$ begin
  if to_regclass('public.supplier_claims') is not null or to_regclass('public.supplier_claim_ops') is not null
     or to_regclass('public.supplier_claim_events') is not null then
    raise exception 'shift_claims_bread refused: already applied (supplier_claims exists). Roll it back first to re-apply.';
  end if;
  if to_regclass('public.invoice_lines') is null or to_regclass('public.delivery_tasks') is null
     or to_regclass('public.delivery_receipts') is null or to_regclass('public.v_order_requests') is null
     or to_regclass('public.v_new_stock_awaiting_price') is null or to_regclass('public.supplier_schedules') is null then
    raise exception 'shift_claims_bread refused: a table or view it reads is missing';
  end if;
  if to_regprocedure('public.order_request_json(bigint)') is null or to_regprocedure('public.order_staff_ok(text)') is null then
    raise exception 'shift_claims_bread refused: ordering_v1_01 helpers are missing';
  end if;
end $rerun$;

-- 1. claims ---------------------------------------------------------------------------------------------------------
create table public.supplier_claims (
  id bigint generated always as identity primary key,
  invoice_line_id bigint not null references public.invoice_lines(id),
  source_id text not null,
  line_no integer not null,
  supplier text,
  invoice_number text,
  invoice_date date,
  department text,
  description text not null,
  unit text,
  invoiced_qty numeric not null check (invoiced_qty > 0),
  kind text not null check (kind in ('short', 'damaged')),
  qty_received numeric not null check (qty_received >= 0),
  qty_affected numeric not null check (qty_affected > 0),
  report_note text check (report_note is null or length(report_note) <= 300),
  reported_by text not null check (length(reported_by) between 1 and 40),
  reported_at timestamptz not null default now(),
  status text not null default 'reported' check (status in ('reported', 'replacement_due', 'credit_received', 'closed')),
  closed_evidence text check (closed_evidence is null or length(closed_evidence) <= 300),
  closed_by text,
  closed_at timestamptz,
  updated_at timestamptz not null default now(),
  constraint supplier_claims_qty check (qty_received <= invoiced_qty and qty_affected <= invoiced_qty
    and (kind <> 'short' or qty_affected <= invoiced_qty - qty_received)
    and (kind <> 'damaged' or qty_affected <= qty_received)),
  constraint supplier_claims_close check ((status = 'closed') = (closed_at is not null)
    and (status <> 'closed' or nullif(btrim(closed_evidence), '') is not null))
);
-- one open claim per invoice line and kind; a closed claim does not block a new one
create unique index supplier_claims_one_open on public.supplier_claims (invoice_line_id, kind) where status <> 'closed';
create index supplier_claims_status_idx on public.supplier_claims (status, reported_at desc);

create table public.supplier_claim_events (
  id bigint generated always as identity primary key,
  claim_id bigint not null references public.supplier_claims(id),
  action text not null check (action in ('report', 'note', 'replacement_due', 'credit_received', 'closed')),
  from_status text,
  to_status text,
  note text check (note is null or length(note) <= 300),
  by_name text not null,
  at timestamptz not null default now()
);
create index supplier_claim_events_claim_idx on public.supplier_claim_events (claim_id, id);

-- op_id replay: the stored answer for a retried report or update; a reuse with other details is op_conflict
create table public.supplier_claim_ops (
  op_id uuid primary key,
  claim_id bigint references public.supplier_claims(id),
  op_body jsonb not null,
  result jsonb not null,
  created_at timestamptz not null default now()
);

alter table public.supplier_claims enable row level security;
alter table public.supplier_claim_events enable row level security;
alter table public.supplier_claim_ops enable row level security;
revoke all on public.supplier_claims, public.supplier_claim_events, public.supplier_claim_ops from public, anon, authenticated;

-- pilot window (Melbourne dates). Reporting only; everything else keeps working after it ends.
create or replace function public.claim_pilot(p_now timestamptz default now()) returns jsonb
language sql stable set search_path to 'public' as $$
  select jsonb_build_object('from', date '2026-12-05', 'to', date '2026-12-18',
           'open', (p_now at time zone 'Australia/Melbourne')::date between date '2026-12-05' and date '2026-12-18')
$$;

-- one claim as JSON. Costs (the invoice's ex-GST unit price x affected qty) only for the owner; nothing is posted.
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

create or replace function public.claim_reply(p_http int, p_body jsonb) returns jsonb
language sql immutable as $$ select jsonb_build_object('http', p_http, 'body', p_body) $$;

-- staff or Josh report a short/damaged line. Returns {http, body}. Idempotent per op_id.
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

-- add a note (staff or Josh), or (Josh only) change the status. Closing needs an evidence note. Idempotent per op_id.
create or replace function public.claim_update(p_op_id uuid, p_id bigint, p_action text, p_note text, p_by text,
  p_owner boolean default false, p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_note text := nullif(left(btrim(coalesce(p_note, '')), 300), '');
  v_body jsonb; o record; c record; v_res jsonb;
  bad constant text := 'invalid';
begin
  if p_op_id is null then return claim_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Missing op_id.')); end if;
  if p_action is null or p_action not in ('note', 'replacement_due', 'credit_received', 'closed') then
    return claim_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Unknown action.'));
  end if;
  if p_action <> 'note' and not p_owner then
    return claim_reply(403, jsonb_build_object('ok', false, 'code', 'owner_only', 'error', 'Only Josh can change a claim''s status.'));
  end if;
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return claim_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Pick your name first.'));
  end if;
  if p_action in ('note', 'closed') and v_note is null then
    return claim_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error',
      case when p_action = 'closed' then 'Add the evidence first (credit note number, or the replacement''s invoice/date).'
           else 'Type the note first.' end));
  end if;
  v_body := jsonb_build_object('action', p_action, 'id', p_id, 'note', v_note, 'by', v_by);
  perform pg_advisory_xact_lock(hashtext('supplier_claim_op:' || p_op_id::text));
  select * into o from supplier_claim_ops where op_id = p_op_id;
  if found then
    if o.op_body = v_body then return jsonb_set(o.result, '{body,replayed}', 'true'); end if;
    return claim_reply(409, jsonb_build_object('ok', false, 'code', 'op_conflict', 'error', 'This was already sent with different details.'));
  end if;
  select * into c from supplier_claims where id = p_id for update;
  if not found then return claim_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Claim not found.')); end if;
  if c.status = 'closed' then
    return claim_reply(409, jsonb_build_object('ok', false, 'code', 'already_closed', 'error', 'This claim is already closed.',
                                               'claim', claim_json(p_id, p_owner)));
  end if;
  if p_action = 'note' then
    insert into supplier_claim_events (claim_id, action, note, by_name, at) values (p_id, 'note', v_note, v_by, p_now);
    update supplier_claims set updated_at = p_now where id = p_id;
    v_res := claim_reply(200, jsonb_build_object('ok', true, 'claim', claim_json(p_id, p_owner)));
  elsif c.status = p_action then
    v_res := claim_reply(200, jsonb_build_object('ok', true, 'unchanged', true, 'claim', claim_json(p_id, p_owner)));
  elsif p_action = 'replacement_due' and c.status = 'credit_received' then
    return claim_reply(409, jsonb_build_object('ok', false, 'code', 'bad_step', 'error', 'A credit is already recorded. Close the claim instead.',
                                               'claim', claim_json(p_id, p_owner)));
  else
    update supplier_claims
       set status = p_action, updated_at = p_now,
           closed_evidence = case when p_action = 'closed' then v_note end,
           closed_by = case when p_action = 'closed' then v_by end,
           closed_at = case when p_action = 'closed' then p_now end
     where id = p_id;
    insert into supplier_claim_events (claim_id, action, from_status, to_status, note, by_name, at)
    values (p_id, p_action, c.status, p_action, v_note, v_by, p_now);
    v_res := claim_reply(200, jsonb_build_object('ok', true, 'claim', claim_json(p_id, p_owner)));
  end if;
  insert into supplier_claim_ops (op_id, claim_id, op_body, result) values (p_op_id, p_id, v_body, v_res);
  return v_res;
end $$;

-- open claims (any age) and claims closed in the last 14 days, newest first
create or replace function public.claim_list(p_owner boolean default false, p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('pilot', claim_pilot(p_now),
           'claims', coalesce((select jsonb_agg(claim_json(c.id, p_owner) order by (c.status = 'closed'), c.reported_at desc, c.id desc)
                                 from supplier_claims c
                                where c.status <> 'closed' or c.closed_at >= p_now - interval '14 days'), '[]'::jsonb))
$$;

-- 2. This shift (read-only) -------------------------------------------------------------------------------------------
create or replace function public.shift_handover(p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with b as (
    select (p_now at time zone 'Australia/Melbourne')::date as today,
           ((p_now at time zone 'Australia/Melbourne')::date)::timestamp at time zone 'Australia/Melbourne' as since,
           ((p_now at time zone 'Australia/Melbourne')::date - 1)::timestamp at time zone 'Australia/Melbourne' as since_yesterday
  ),
  ready as (   -- new products in Square with a price: print the label (same rule as Recent deliveries)
    select r.id, r.origin, r.supplier, r.department, r.submitted_at, r.source_id
      from delivery_receipts r, b
     where not coalesce(r.is_fixture, false) and r.status = 'submitted' and r.setup_status = 'ready'
       and r.submitted_at >= b.since_yesterday
       and not exists (select 1 from v_new_stock_awaiting_price a where a.receipt_id = r.id)
  )
  select jsonb_build_object(
    'today', b.today, 'since', b.since, 'now', p_now,
    'counts_open', coalesce((select jsonb_agg(jsonb_build_object('task_id', t.id, 'source_id', t.source_id, 'supplier', t.supplier,
                       'invoice_date', t.invoice_date, 'description', t.info->>'description') order by t.invoice_date, t.id)
                       from delivery_tasks t where t.kind = 'count' and t.status = 'open'), '[]'::jsonb),
    'counts_done', coalesce((select jsonb_agg(jsonb_build_object('task_id', t.id, 'supplier', t.supplier,
                       'description', t.info->>'description', 'count', t.answer->'count', 'status', t.status,
                       'setup', t.answer->>'setup', 'by', t.done_by, 'at', t.done_at) order by t.done_at)
                       from delivery_tasks t where t.kind = 'count' and t.status in ('done', 'escalated') and t.done_at >= b.since), '[]'::jsonb),
    'tags_open', coalesce((select jsonb_agg(jsonb_build_object('task_id', t.id, 'source_id', t.source_id, 'supplier', t.supplier,
                       'name', t.info->>'name') order by t.invoice_date, t.id)
                       from delivery_tasks t where t.kind = 'tag' and t.status = 'open'), '[]'::jsonb),
    'tags_done_today', (select count(*) from delivery_tasks t where t.kind = 'tag' and t.status = 'done' and t.done_at >= b.since),
    'labels_ready', coalesce((select jsonb_agg(jsonb_build_object('receipt_id', r.id, 'kind', case when r.origin = 'photo' then 'photo' else 'count' end,
                       'supplier', r.supplier, 'department', r.department, 'at', r.submitted_at,
                       'description', case when r.origin = 'invoice_line' then
                         (select t.info->>'description' from delivery_tasks t where 'count-job:' || t.id::text = r.source_id) end)
                       order by r.submitted_at) from ready r), '[]'::jsonb),
    'low_on_order', coalesce((select jsonb_agg(order_request_json(v.id) order by v.requested_at)
                       from v_order_requests v where v.effective_status = 'on_order'), '[]'::jsonb),
    'low_open', coalesce((select jsonb_agg(order_request_json(v.id) order by v.requested_at)
                       from v_order_requests v where v.effective_status = 'open'), '[]'::jsonb),
    'low_arrived_today', coalesce((select jsonb_agg(order_request_json(v.id) order by v.effective_closed_at)
                       from v_order_requests v where v.effective_status = 'received' and v.effective_closed_at >= b.since), '[]'::jsonb),
    'claims_open', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'supplier', c.supplier, 'description', c.description,
                       'kind', c.kind, 'qty_affected', c.qty_affected, 'status', c.status) order by c.reported_at)
                       from supplier_claims c where c.status <> 'closed'), '[]'::jsonb))
    from b
$$;

-- 3. bread order helper (read-only, owner) ---------------------------------------------------------------------------
-- p_weekday: ISO day of the delivery (1 Mon .. 7 Sun). p_today: Melbourne date; invoices dated after it are ignored.
create or replace function public.bread_order_helper(p_supplier text, p_weekday int, p_today date, p_weeks int default 8) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with prm as (
    select p_supplier as sup, p_weekday as wd, p_today as today, greatest(2, least(coalesce(p_weeks, 8), 26)) as weeks,
           p_today + (((p_weekday - extract(isodow from p_today)::int + 6) % 7) + 1) as target
  ),
  inv as (   -- one row per invoice; the delivery date is the linked docket photo's date when there is one
    select l.source_id, min(l.invoice_date) as invoice_date, min(l.invoice_number) as invoice_number
      from invoice_lines l, prm where l.supplier = prm.sup and l.invoice_date is not null group by l.source_id
  ),
  dated as (
    select i.*, v.d as verified_date, coalesce(v.d, i.invoice_date) as ddate
      from inv i left join lateral (
        select min((r.created_at at time zone 'Australia/Melbourne')::date) as d from delivery_receipts r
         where r.pdf_source_id = i.source_id and r.origin = 'photo' and not coalesce(r.is_fixture, false) and r.status <> 'cancelled') v on true
  ),
  hist as (   -- a future-dated invoice stays out even when an earlier docket photo gives its delivery date
    select d.* from dated d, prm where d.invoice_date <= prm.today and d.ddate <= prm.today and d.ddate > prm.today - prm.weeks * 7),
  sel as (select h.* from hist h, prm where extract(isodow from h.ddate) = prm.wd),
  lines as (
    select l.*, s.ddate,
           btrim(regexp_replace(regexp_replace(lower(coalesce(l.description, '')), '[-–]+', ' ', 'g'), '\s+', ' ', 'g')) as norm,
           case when coalesce(l.kind, 'invoice') <> 'invoice' or coalesce(l.qty, 0) <= 0 then 'not an invoice line'
                when l.description ~* '^\s*(delivery|freight|postage|courier|fuel)\M' or l.description ~* '\m(fee|surcharge)s?\M' then 'delivery or fee'
                when l.description ~* '\m(gingerbread|biscuits?|cookies?|brownies?|cakes?)\M' then 'not bread'
           end as excluded
      from invoice_lines l join sel s on s.source_id = l.source_id
  ),
  days as (select distinct ddate from sel),
  nd as (select count(*)::int as n from days),
  prods as (select norm from lines where excluded is null group by norm),
  grid as (   -- every product x every delivery day of this weekday; absent = 0
    select p.norm, d.ddate, coalesce((select sum(l.qty) from lines l where l.norm = p.norm and l.ddate = d.ddate and l.excluded is null), 0) as qty
      from prods p cross join days d
  ),
  stats as (
    select g.norm, count(*) filter (where g.qty > 0)::int as present,
           percentile_cont(0.5) within group (order by g.qty) as median, min(g.qty) as lo, max(g.qty) as hi,
           jsonb_agg(jsonb_build_object('date', g.ddate, 'qty', g.qty) order by g.ddate) as by_day
      from grid g group by g.norm
  ),
  names as (   -- most common invoiced spelling, and every spelling seen
    select norm, (array_agg(description order by n desc, description))[1] as name, jsonb_agg(description order by description) as variants
      from (select norm, description, count(*) n from lines where excluded is null group by 1, 2) z group by norm
  ),
  hols(m, d, name) as (values (12, 25, 'Christmas Day'), (12, 26, 'Boxing Day'), (1, 1, 'New Year''s Day'),
                              (1, 26, 'Australia Day'), (4, 25, 'Anzac Day')),
  near as (
    select h.name, make_date(y, h.m, h.d) as on_date
      from hols h, prm, generate_series(extract(year from prm.target)::int - 1, extract(year from prm.target)::int + 1) y
     where abs(make_date(y, h.m, h.d) - prm.target) <= 3
  )
  select jsonb_build_object(
    'supplier', prm.sup, 'weekday', prm.wd, 'today', prm.today, 'delivery_date', prm.target, 'weeks', prm.weeks,
    'schedule', (select jsonb_build_object('delivery_days', s.delivery_days, 'standing_order', s.standing_order,
                   'standing_order_note', s.standing_order_note) from supplier_schedules s
                  where s.supplier_key = lower(prm.sup) or s.supplier_label = prm.sup limit 1),
    'weekdays', coalesce((select jsonb_object_agg(w, n) from (select extract(isodow from ddate)::int w, count(*) n from hist group by 1) z), '{}'::jsonb),
    'future_ignored', (select count(*) from dated d where d.invoice_date > prm.today or d.ddate > prm.today),
    'deliveries', coalesce((select jsonb_agg(jsonb_build_object('date', s.ddate, 'invoice_date', s.invoice_date,
                     'invoice_number', s.invoice_number, 'basis', case when s.verified_date is not null then 'verified' else 'invoice_date' end)
                     order by s.ddate, s.source_id) from sel s), '[]'::jsonb),
    'verified', (select count(*) from sel where verified_date is not null),
    'proxy', (select count(*) from sel where verified_date is null),
    'products', coalesce((select jsonb_agg(jsonb_build_object('key', st.norm, 'name', nm.name, 'variants', nm.variants,
                     'present', st.present, 'deliveries', nd.n, 'median', st.median, 'min', st.lo, 'max', st.hi,
                     'suggested', round(st.median::numeric)::int, 'by_day', st.by_day,
                     'flags', to_jsonb(array_remove(array[
                        case when nd.n < 4 then 'few_deliveries' end,
                        case when st.present * 2 < nd.n then 'occasional' end,
                        case when st.hi - st.lo > greatest(1, st.median * 0.5) then 'varies' end,
                        case when jsonb_array_length(nm.variants) > 1 then 'name_variants' end], null)))
                     order by st.present desc, nm.name) from stats st join names nm using (norm), nd), '[]'::jsonb),
    'excluded', coalesce((select jsonb_agg(jsonb_build_object('description', x.description, 'reason', x.excluded, 'lines', x.n) order by x.excluded, x.description)
                     from (select description, excluded, count(*) n from lines where excluded is not null group by 1, 2) x), '[]'::jsonb),
    'holidays', coalesce((select jsonb_agg(jsonb_build_object('name', n.name, 'date', n.on_date) order by n.on_date) from near n), '[]'::jsonb))
    from prm
$$;

-- 4. privileges: service_role only ------------------------------------------------------------------------------------
do $g$
declare f text;
begin
  foreach f in array array['public.claim_pilot(timestamptz)', 'public.claim_json(bigint,boolean)', 'public.claim_reply(integer,jsonb)',
    'public.claim_report(uuid,text,integer,text,numeric,numeric,text,text,boolean,timestamptz)',
    'public.claim_update(uuid,bigint,text,text,text,boolean,timestamptz)', 'public.claim_list(boolean,timestamptz)',
    'public.shift_handover(timestamptz)', 'public.bread_order_helper(text,integer,date,integer)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $g$;
grant select, insert, update on public.supplier_claims, public.supplier_claim_events, public.supplier_claim_ops to service_role;
