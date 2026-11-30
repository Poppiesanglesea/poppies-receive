-- ordering_v1_01 — supplier ordering calendar, staff "Running low" requests, owner "Due today" board. 30 Nov 2026.
-- STATUS: APPLIED 30 Nov 2026 (~20:33-20:37 Melbourne, from reviewed commit 03c0ce3). Do not re-run (its guard refuses).
-- Handover: docs/handover-2026-11-30-ordering-v1.md (Live status).
-- Tests: db/tests/ordering_v1_rollback_test.sql (one query appended after this file; always raises, so it rolls back).
--
-- Suggest-only. Nothing here places an order, emails a supplier, changes Square, stock, prices or invoices.
--
-- What it does
--  * supplier_schedules: nine new nullable columns (order_days, cutoff_local, delivery_days, order_channel,
--    order_target, standing_order, standing_order_note, departments, schedule_confirmed_on) with checks.
--    No existing column, row or value changes. No defaults, so unknown stays unknown (null).
--  * New table order_requests (staff "Running low"); new tables order_request_add_ops (op_id replay when an add points
--    at an existing request) and order_request_ops (op_id replay for owner status changes).
--  * New view v_order_requests: the effective status of each request. Auto-close is a view-time rule: an open or
--    on-order request for a stock item reads as 'received' once a delivery for that item is booked into stock_ledger
--    (movement_type 'delivery', qty_base > 0) with created_at after requested_at. ingest_invoice_line is not touched,
--    nothing is scheduled, and the rule needs no job to run.
--  * RPCs (service_role only, SECURITY DEFINER like the delivery_* functions): order_request_add, order_request_list_open,
--    order_request_set_status (owner), order_item_search, order_due_today, order_schedule_list (owner),
--    order_schedule_upsert (owner); helpers order_staff_ok, order_supplier_name, order_item_supplier,
--    order_request_json, order_weekday.
--  * Order-sheet snapshot: v_supplier_order_sheet takes 7-11 s to read (live, 30 Nov), longer than the API's 8 s
--    statement timeout. order_sheet_refresh() copies the lines the board needs (needs_order, or held with a reason
--    other than "above reorder point") into order_sheet_snapshot; pg_cron job 'order-sheet-snapshot' runs it every
--    20 minutes with its own statement timeout. order_due_today reads the snapshot and reports when it was built.
--  * delivery_app_selfcheck: now also checks order_% functions and that anon cannot read the new tables/view
--    (anchored, asserted patch; backup label 'pre-ordering-v1-2026-11-30').
-- Mutations on apply: nine new empty columns, three new tables (two empty; the snapshot is filled once from the order
-- sheet), one view, functions, one function replacement, two function_backup rows (before and after the selfcheck patch), one pg_cron job. No data written to supplier_schedules or any other existing table.
-- Rollback: db/rollback/20261130_ordering_v1_01_rollback.sql

-- re-run guard: a second run would overwrite the selfcheck rollback point with this migration's own definition.
do $rerun$ begin
  if to_regclass('public.order_requests') is not null then
    raise exception 'ordering_v1_01 refused: it is already applied (order_requests exists). Roll it back first to re-apply.';
  end if;
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'supplier_schedules'
              and column_name in ('order_days', 'cutoff_local', 'delivery_days', 'order_channel', 'order_target',
                                  'standing_order', 'standing_order_note', 'departments', 'schedule_confirmed_on')) then
    raise exception 'ordering_v1_01 refused: supplier_schedules already has one of the new columns';
  end if;
  if to_regclass('public.supplier_schedules') is null or to_regclass('public.v_supplier_order_sheet') is null
     or to_regclass('public.supplier_product_map') is null or to_regclass('public.stock_ledger') is null then
    raise exception 'ordering_v1_01 refused: a table or view it reads is missing';
  end if;
  if to_regclass('cron.job') is null then raise exception 'ordering_v1_01 refused: pg_cron is not installed'; end if;
  if exists (select 1 from cron.job where jobname = 'order-sheet-snapshot') then
    raise exception 'ordering_v1_01 refused: cron job order-sheet-snapshot already exists';
  end if;
  if to_regprocedure('public.delivery_app_selfcheck()') is null or to_regprocedure('public.canonical_supplier(text)') is null then
    raise exception 'ordering_v1_01 refused: delivery_app_selfcheck or canonical_supplier is missing';
  end if;
end $rerun$;

-- 0. backup (restorable with fn_backup_restore('delivery_app_selfcheck', 'pre-ordering-v1-2026-11-30'))
insert into public.function_backup (label, fn_name, signature, definition)
select 'pre-ordering-v1-2026-11-30', p.proname, p.oid::regprocedure::text, pg_get_functiondef(p.oid)
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace and p.prokind = 'f' and p.proname = 'delivery_app_selfcheck';

-- 1. supplier_schedules: additive columns (all nullable, no defaults: no row is written)
alter table public.supplier_schedules
  add column order_days text[],
  add column cutoff_local time,                 -- Australia/Melbourne wall-clock time on an order day
  add column delivery_days text[],
  add column order_channel text,
  add column order_target text,                 -- where the order goes: portal/app name, form name, contact (no secrets)
  add column standing_order boolean,
  add column standing_order_note text,
  add column departments text[],
  add column schedule_confirmed_on date;        -- null = values are unconfirmed (guessed or not yet filled)
alter table public.supplier_schedules
  add constraint supplier_schedules_order_days_chk
    check (order_days is null or (order_days <@ array['Mon','Tue','Wed','Thu','Fri','Sat','Sun']::text[] and cardinality(order_days) between 1 and 7)),
  add constraint supplier_schedules_delivery_days_chk
    check (delivery_days is null or (delivery_days <@ array['Mon','Tue','Wed','Thu','Fri','Sat','Sun']::text[] and cardinality(delivery_days) between 1 and 7)),
  add constraint supplier_schedules_order_channel_chk
    check (order_channel is null or order_channel in ('ordermentum', 'portal', 'email', 'excel_form', 'phone', 'rep', 'other')),
  add constraint supplier_schedules_order_target_chk check (order_target is null or length(order_target) <= 300),
  add constraint supplier_schedules_standing_note_chk check (standing_order_note is null or length(standing_order_note) <= 300),
  add constraint supplier_schedules_departments_chk
    check (departments is null or (departments <@ array['Cafe','Garden','Gift Store','Grocer']::text[] and cardinality(departments) between 1 and 4));

-- 2. order_requests: staff "Running low" (one row per request; op_id makes a retried add idempotent)
create table public.order_requests (
  id bigint generated always as identity primary key,
  stock_item_id bigint references public.stock_items(id),
  free_text text,
  supplier text,                                -- suppliers.name; from supplier_product_map unless overridden
  supplier_source text not null default 'none' check (supplier_source in ('product_map', 'staff', 'owner', 'none')),
  department text check (department is null or department in ('Cafe', 'Garden', 'Gift Store', 'Grocer')),
  qty_hint text check (qty_hint is null or length(qty_hint) <= 40),
  note text check (note is null or length(note) <= 300),
  requested_by text not null check (length(requested_by) between 1 and 40),
  requested_at timestamptz not null default now(),
  status text not null default 'open' check (status in ('open', 'on_order', 'received', 'cancelled')),
  closed_at timestamptz,
  closed_by text check (closed_by is null or length(closed_by) <= 40),
  op_id uuid not null unique,
  op_body jsonb not null,                       -- the normalised request, to tell a replay from a different reuse of op_id
  constraint order_requests_item_or_text check (stock_item_id is not null or nullif(btrim(free_text), '') is not null),
  constraint order_requests_free_text_len check (free_text is null or length(free_text) <= 120),
  constraint order_requests_closed check ((status in ('received', 'cancelled')) = (closed_at is not null))
);
create index order_requests_item_idx on public.order_requests (stock_item_id) where stock_item_id is not null;
create index order_requests_status_idx on public.order_requests (status);

create table public.order_request_ops (
  op_id uuid primary key,
  request_id bigint not null references public.order_requests(id),
  status text not null,
  by_name text not null,
  result jsonb not null,
  created_at timestamptz not null default now()
);
-- an add whose answer was "already on the list": the op_id, its normalised input and the request it pointed at, so a
-- retry replays that answer (even after the request closes) and a reuse with other details is an op_conflict
create table public.order_request_add_ops (
  op_id uuid primary key,
  request_id bigint not null references public.order_requests(id),
  op_body jsonb not null,
  created_at timestamptz not null default now()
);
alter table public.order_requests enable row level security;
alter table public.order_request_ops enable row level security;
alter table public.order_request_add_ops enable row level security;
revoke all on public.order_requests, public.order_request_ops, public.order_request_add_ops from public, anon, authenticated;

-- 3. effective status (auto-close at read time). A request with no stock item (free text) never auto-closes.
create view public.v_order_requests as
select r.id, r.stock_item_id, r.free_text, r.supplier, r.supplier_source, r.department, r.qty_hint, r.note,
       r.requested_by, r.requested_at, r.status,
       case when r.status in ('open', 'on_order') and d.received_at is not null then 'received' else r.status end as effective_status,
       case when r.status in ('open', 'on_order') and d.received_at is not null then d.received_at else r.closed_at end as effective_closed_at,
       case when r.status in ('open', 'on_order') and d.received_at is not null then 'delivery' else r.closed_by end as effective_closed_by
  from public.order_requests r
  left join lateral (select min(l.created_at) as received_at from public.stock_ledger l
                      where r.stock_item_id is not null and l.stock_item_id = r.stock_item_id
                        and l.movement_type = 'delivery' and l.qty_base > 0 and l.created_at > r.requested_at) d on true;
revoke all on public.v_order_requests from public, anon, authenticated;
grant select on public.v_order_requests to service_role;

-- 3b. order-sheet snapshot (the board reads this; see header)
create table public.order_sheet_snapshot (
  stock_item_id bigint, name text, supplier text, sname text, count_unit text, on_hand numeric, needs_order boolean,
  order_packs numeric, pack_label text, pack_size numeric, line_value numeric, order_hold_reason text, planning_basis text,
  last_delivery date);
create index order_sheet_snapshot_sname_idx on public.order_sheet_snapshot (sname);
create table public.order_sheet_snapshot_meta (id smallint primary key check (id = 1), built_at timestamptz not null, lines integer not null, ms integer not null);
alter table public.order_sheet_snapshot enable row level security;
alter table public.order_sheet_snapshot_meta enable row level security;
revoke all on public.order_sheet_snapshot, public.order_sheet_snapshot_meta from public, anon, authenticated;

-- 4. helpers
create or replace function public.order_weekday(p_date date) returns text
language sql immutable set search_path to 'public' as $$
  select (array['Mon','Tue','Wed','Thu','Fri','Sat','Sun'])[extract(isodow from p_date)::int]
$$;

-- the staff list the app already uses (app_config.delivery_staff_names, comma separated)
create or replace function public.order_staff_ok(p_by text) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select coalesce(btrim(p_by) <> '' and btrim(p_by) in (
    select btrim(x) from regexp_split_to_table(coalesce((select value from app_config where key = 'delivery_staff_names'), ''), ',') x
     where btrim(x) <> ''), false)
$$;

-- suppliers.name for a schedule key/label, an order-sheet supplier or a product-map supplier. Tries canonical_supplier,
-- then without a leading "The " (e.g. "The Forage Company"); falls back to canonical_supplier's own answer.
create or replace function public.order_supplier_name(p text) returns text
language sql stable set search_path to 'public' as $$
  select coalesce(
    (select s.name from suppliers s where s.name = canonical_supplier(p)),
    (select s.name from suppliers s where s.name = canonical_supplier(regexp_replace(btrim(coalesce(p, '')), '^the\s+', '', 'i'))),
    canonical_supplier(p))
$$;

-- supplier for a stock item: the most recent supplier_product_map row with a supplier
create or replace function public.order_item_supplier(p_stock_item_id bigint) returns text
language sql stable security definer set search_path to 'public' as $$
  select order_supplier_name(m.supplier) from supplier_product_map m
   where m.stock_item_id = p_stock_item_id and nullif(btrim(m.supplier), '') is not null
   order by m.effective_from desc nulls last, m.id desc limit 1
$$;

create or replace function public.order_request_json(p_id bigint) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('id', r.id, 'stock_item_id', r.stock_item_id, 'name', coalesce(s.name, r.free_text),
           'free_text', r.free_text, 'supplier', r.supplier, 'supplier_source', r.supplier_source,
           'department', coalesce(r.department, s.department), 'qty_hint', r.qty_hint, 'note', r.note,
           'requested_by', r.requested_by, 'requested_at', r.requested_at, 'status', r.effective_status,
           'closed_at', r.effective_closed_at, 'closed_by', r.effective_closed_by)
    from v_order_requests r left join stock_items s on s.id = r.stock_item_id
   where r.id = p_id
$$;

-- 5. staff: search active stock items by name words (any order) or barcode (Square UPC of the linked variation)
create or replace function public.order_item_search(p_q text) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with q as (select replace(replace(btrim(coalesce(p_q, '')), '%', ''), '_', '') q),
  code as (select ltrim(q, '0') c from q where q ~ '^\d{6,14}$'),
  by_code as (
    select m.stock_item_id id from square_sync_map m join square_variation_identity v on v.variation_id = m.square_variation_id, code
     where ltrim(v.upc, '0') = code.c
    union
    select m.retail_stock_item_id from square_sales_map m join square_variation_identity v on v.variation_id = m.square_variation_id, code
     where m.active and m.retail_stock_item_id is not null and ltrim(v.upc, '0') = code.c),
  hits as (
    select s.id, s.name, s.department from stock_items s, q
     where length(q.q) >= 2 and s.is_active and not s.archived
       and (s.id in (select id from by_code)
            or not exists (select 1 from regexp_split_to_table(q.q, '\s+') w where w <> '' and s.name not ilike '%' || w || '%'))
     order by (s.id in (select id from by_code)) desc, s.name limit 20)
  select coalesce(jsonb_agg(jsonb_build_object(
           'stock_item_id', h.id, 'name', h.name, 'department', h.department, 'supplier', order_item_supplier(h.id),
           'open_request', (select order_request_json(r.id) from v_order_requests r
                             where r.stock_item_id = h.id and r.effective_status in ('open', 'on_order')
                             order by r.requested_at desc limit 1))
         order by (h.id in (select id from by_code)) desc, h.name), '[]'::jsonb)
    from hits h
$$;

-- 6a. replay of an add by op_id (order_requests.op_id for a new request, order_request_add_ops for "already on the
-- list"). Null when the op_id is unused.
create or replace function public.order_request_replay(p_op_id uuid, p_norm jsonb) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare r record;
begin
  select id, op_body, false as listed into r from order_requests where op_id = p_op_id;
  if not found then select request_id as id, op_body, true as listed into r from order_request_add_ops where op_id = p_op_id; end if;
  if not found then return null; end if;
  if r.op_body is distinct from p_norm then
    return jsonb_build_object('http', 409, 'body', jsonb_build_object('ok', false, 'code', 'op_conflict', 'error', 'This request was already sent with different details.'));
  end if;
  return jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'replayed', true, 'already_listed', r.listed, 'request', order_request_json(r.id)));
end $$;

-- 6. staff: add a request. Returns {http, body}. Idempotent per op_id: a retry with the same op_id and the same request
-- replays the stored answer; the same op_id with a different request is 409 op_conflict. An item (or the same free
-- text) that is already open or on order is not added twice: 200 with already_listed and the existing request.
create or replace function public.order_request_add(p_body jsonb, p_op_id uuid, p_by text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_item bigint; v_text text; v_sup text; v_src text := 'none'; v_dept text; v_qty text; v_note text; v_norm jsonb;
  s record; r record; v_id bigint; v_raw text; v_rep jsonb;
begin
  if p_op_id is null then return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Missing op_id.')); end if;
  if not order_staff_ok(p_by) then return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.')); end if;
  if p_body is null or jsonb_typeof(p_body) <> 'object' then return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Bad request.')); end if;

  v_raw := p_body->>'stock_item_id';
  if v_raw is not null and v_raw !~ '^[1-9][0-9]{0,15}$' then
    return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick the product.'));
  end if;
  v_item := v_raw::bigint;
  v_text := nullif(btrim(regexp_replace(coalesce(p_body->>'free_text', ''), '\s+', ' ', 'g')), '');
  if v_item is null and v_text is null then return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick the product, or type what is running low.')); end if;
  if v_item is not null and v_text is not null then return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick the product or type it, not both.')); end if;
  if length(v_text) > 120 then return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Keep the name under 120 characters.')); end if;
  v_qty := nullif(btrim(coalesce(p_body->>'qty_hint', '')), '');
  v_note := nullif(btrim(coalesce(p_body->>'note', '')), '');
  if length(v_qty) > 40 or length(v_note) > 300 then return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Too much text.')); end if;
  v_dept := nullif(btrim(coalesce(p_body->>'department', '')), '');
  if v_dept is not null and v_dept not in ('Cafe', 'Garden', 'Gift Store', 'Grocer') then
    return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Unknown department.'));
  end if;
  if nullif(btrim(coalesce(p_body->>'supplier', '')), '') is not null then
    select x.name into v_sup from suppliers x where x.name = order_supplier_name(p_body->>'supplier');
    if v_sup is null then return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Unknown supplier.')); end if;
    v_src := 'staff';
  end if;
  v_norm := jsonb_build_object('stock_item_id', v_item, 'free_text', v_text, 'supplier', v_sup, 'department', v_dept,
                               'qty_hint', v_qty, 'note', v_note, 'by', btrim(p_by));

  -- one call per op_id at a time, whatever item it names: order_requests.op_id and order_request_add_ops.op_id are
  -- separate unique indexes, so without this two calls with the same op_id for different items could each record it.
  -- Lock order is always op_id, then item (below); held to commit.
  perform pg_advisory_xact_lock(hashtext('order_request_op:' || p_op_id::text));
  -- replay (a new request or an "already on the list" answer, stored per op_id)
  v_rep := order_request_replay(p_op_id, v_norm);
  if v_rep is not null then return v_rep; end if;

  if v_item is not null then
    select * into s from stock_items where id = v_item;
    if not found or not s.is_active or s.archived then
      return jsonb_build_object('http', 404, 'body', jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'That product is not active.'));
    end if;
    v_dept := coalesce(v_dept, s.department);
    if v_sup is null then v_sup := order_item_supplier(v_item); if v_sup is not null then v_src := 'product_map'; end if; end if;
  end if;

  -- one open request per item (or per free text): serialise concurrent adds of the same thing
  perform pg_advisory_xact_lock(hashtext('order_request:' || coalesce(v_item::text, 'text:' || lower(v_text))));
  -- a concurrent retry of this op_id may have committed while this call waited for the lock: replay it, don't re-decide
  v_rep := order_request_replay(p_op_id, v_norm);
  if v_rep is not null then return v_rep; end if;
  select r2.id into v_id from v_order_requests r2
   where r2.effective_status in ('open', 'on_order')
     and ((v_item is not null and r2.stock_item_id = v_item)
          or (v_item is null and r2.stock_item_id is null and lower(btrim(r2.free_text)) = lower(v_text)))
   order by r2.requested_at desc limit 1;
  if v_id is not null then
    insert into order_request_add_ops (op_id, request_id, op_body) values (p_op_id, v_id, v_norm);
    return jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'already_listed', true, 'request', order_request_json(v_id)));
  end if;

  insert into order_requests (stock_item_id, free_text, supplier, supplier_source, department, qty_hint, note, requested_by, op_id, op_body)
  values (v_item, v_text, v_sup, v_src, v_dept, v_qty, v_note, btrim(p_by), p_op_id, v_norm)
  returning id into v_id;
  return jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'request', order_request_json(v_id)));
exception when unique_violation then
  -- a concurrent retry of the same op_id committed first: replay it
  return coalesce(order_request_replay(p_op_id, v_norm),
    jsonb_build_object('http', 409, 'body', jsonb_build_object('ok', false, 'code', 'op_conflict', 'error', 'This request was already sent with different details.')));
end $$;

-- 7. open requests (effective open or on order), newest first; optional supplier filter. Read-only.
create or replace function public.order_request_list_open(p_supplier text default null) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select coalesce(jsonb_agg(order_request_json(r.id) order by r.requested_at desc, r.id desc), '[]'::jsonb)
    from v_order_requests r
   where r.effective_status in ('open', 'on_order')
     and (p_supplier is null or r.supplier = order_supplier_name(p_supplier))
$$;

-- 8. owner: change a request's status. Returns {http, body}. Idempotent per op_id.
create or replace function public.order_request_set_status(p_id bigint, p_status text, p_op_id uuid, p_by text default 'Josh') returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare r record; o record; v_cur text; v_res jsonb; v_by text := left(coalesce(nullif(btrim(p_by), ''), 'Josh'), 40);
begin
  if p_op_id is null then return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Missing op_id.')); end if;
  if p_status is null or p_status not in ('open', 'on_order', 'received', 'cancelled') then
    return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Unknown status.'));
  end if;
  -- one call per op_id at a time (lock order: op_id, then the request row below; both held to commit), so a retry
  -- racing its original replays, and a reuse for another request or status is op_conflict, never a key error
  perform pg_advisory_xact_lock(hashtext('order_status_op:' || p_op_id::text));
  select * into o from order_request_ops where op_id = p_op_id;
  if found then
    if o.request_id = p_id and o.status = p_status then return jsonb_set(o.result, '{body,replayed}', 'true'); end if;
    return jsonb_build_object('http', 409, 'body', jsonb_build_object('ok', false, 'code', 'op_conflict', 'error', 'This change was already sent for a different request.'));
  end if;
  select * into r from order_requests where id = p_id for update;
  if not found then return jsonb_build_object('http', 404, 'body', jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Request not found.')); end if;
  select effective_status into v_cur from v_order_requests where id = p_id;
  if v_cur = p_status then
    v_res := jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'unchanged', true, 'request', order_request_json(p_id)));
  elsif v_cur in ('received', 'cancelled') then
    v_res := jsonb_build_object('http', 409, 'body', jsonb_build_object('ok', false, 'code', 'already_closed', 'error', 'This request is already ' || replace(v_cur, '_', ' ') || '.', 'request', order_request_json(p_id)));
  else
    update order_requests
       set status = p_status,
           closed_at = case when p_status in ('received', 'cancelled') then now() end,
           closed_by = case when p_status in ('received', 'cancelled') then v_by end
     where id = p_id;
    v_res := jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'request', order_request_json(p_id)));
  end if;
  insert into order_request_ops (op_id, request_id, status, by_name, result) values (p_op_id, p_id, p_status, v_by, v_res);
  return v_res;
end $$;

-- 8b. rebuild the snapshot from v_supplier_order_sheet (pg_cron; also run once below). Replaces all rows in one
-- transaction, so readers see the old or the new snapshot, never half.
create or replace function public.order_sheet_refresh() returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare t0 timestamptz := clock_timestamp(); n int;
begin
  perform pg_advisory_xact_lock(hashtext('order_sheet_refresh'));
  delete from order_sheet_snapshot;
  with o as materialized (
    select o.stock_item_id, o.name, o.supplier, o.count_unit, o.on_hand, o.needs_order, o.order_packs, o.pack_label,
           o.pack_size, o.line_value, o.order_hold_reason, o.planning_basis, o.last_delivery
      from v_supplier_order_sheet o
     where o.supplier is not null
       and (o.needs_order or (o.order_hold_reason is not null and o.order_hold_reason <> 'above reorder point'))),
  sn as (select distinct o.supplier, order_supplier_name(o.supplier) as n from o)
  insert into order_sheet_snapshot
  select o.stock_item_id, o.name, o.supplier, sn.n, o.count_unit, o.on_hand, o.needs_order, o.order_packs, o.pack_label,
         o.pack_size, o.line_value, o.order_hold_reason, o.planning_basis, o.last_delivery
    from o join sn on sn.supplier = o.supplier;
  get diagnostics n = row_count;
  insert into order_sheet_snapshot_meta (id, built_at, lines, ms)
  values (1, now(), n, (extract(epoch from clock_timestamp() - t0) * 1000)::int)
  on conflict (id) do update set built_at = excluded.built_at, lines = excluded.lines, ms = excluded.ms;
  return jsonb_build_object('ok', true, 'lines', n, 'ms', (extract(epoch from clock_timestamp() - t0) * 1000)::int);
end $$;

-- 9. owner: suppliers due to order on p_date (Melbourne weekday in order_days). One row per supplier, soonest cut-off
-- first (no cut-off last). lines = order-sheet suggestions from the snapshot (needs_order, or held with a reason other
-- than "above reorder point"; sheet_built_at says when it was built) merged with open staff requests for that supplier; each line has source 'suggested', 'staff' or 'both'.
-- Quantities are suggestions only. p_now is for tests; the app leaves it as now().
create or replace function public.order_due_today(p_date date default null, p_now timestamptz default now())
returns table (supplier text, schedule_key text, weekday text, order_days text[], cutoff_local time, cutoff_at timestamptz,
               minutes_to_cutoff integer, cutoff_passed boolean, order_channel text, order_target text,
               min_order_value numeric, min_order_confirmed boolean, free_delivery_over numeric, delivery_fee numeric,
               standing_order boolean, standing_order_note text, delivery_days text[], departments text[], lead_days numeric,
               schedule_confirmed_on date, basket_estimate numeric, basket_lines integer, sheet_built_at timestamptz, lines jsonb)
language sql stable security definer set search_path to 'public' as $$
  with d as (select coalesce(p_date, (p_now at time zone 'Australia/Melbourne')::date) as day),
  due as (
    select distinct on (sn.name) sn.name, sc.*, (d.day + sc.cutoff_local) at time zone 'Australia/Melbourne' as cut_at, d.day
      from supplier_schedules sc
      cross join d
      cross join lateral (select order_supplier_name(coalesce(sc.supplier_label, sc.supplier_key)) as name) sn
     where sc.order_days @> array[order_weekday(d.day)]
     order by sn.name, sc.supplier_key),
  sheet as (select o.* from order_sheet_snapshot o where o.sname in (select name from due)),
  req as (
    select r.*, coalesce(si.name, r.free_text) as item_name from v_order_requests r
      left join stock_items si on si.id = r.stock_item_id
     where r.effective_status in ('open', 'on_order') and r.supplier in (select name from due)),
  lines as (
    select x.sname as supplier, jsonb_build_object(
             'source', case when exists (select 1 from req where req.supplier = x.sname and req.stock_item_id = x.stock_item_id) then 'both' else 'suggested' end,
             'stock_item_id', x.stock_item_id, 'name', x.name, 'needs_order', x.needs_order,
             'order_packs', x.order_packs, 'pack_label', x.pack_label, 'pack_size', x.pack_size, 'count_unit', x.count_unit,
             'on_hand', case when x.planning_basis = 'stock' then x.on_hand end,
             'hold_reason', case when x.order_hold_reason <> 'above reorder point' then x.order_hold_reason end,
             'planning_basis', x.planning_basis, 'last_delivery', x.last_delivery, 'line_value', x.line_value,
             'check_count', x.planning_basis <> 'stock' or x.order_hold_reason is not null,
             'requests', coalesce((select jsonb_agg(order_request_json(req.id) order by req.requested_at) from req
                                    where req.supplier = x.sname and req.stock_item_id = x.stock_item_id), '[]'::jsonb)) as line,
           x.needs_order as need, x.line_value as value, 0 as ord, x.name as sort_name
      from sheet x
    union all
    select q.supplier, jsonb_build_object('source', 'staff', 'stock_item_id', q.stock_item_id, 'name', q.item_name,
             'needs_order', null, 'order_packs', null, 'hold_reason', null, 'check_count', true,
             'requests', jsonb_build_array(order_request_json(q.id))),
           false, null, 1, q.item_name
      from req q
     where q.stock_item_id is null or not exists (select 1 from sheet x where x.sname = q.supplier and x.stock_item_id = q.stock_item_id))
  select due.name, due.supplier_key, order_weekday(due.day), due.order_days, due.cutoff_local, due.cut_at,
         case when due.cut_at is not null then floor(extract(epoch from (due.cut_at - p_now)) / 60)::int end,
         due.cut_at is not null and p_now >= due.cut_at,
         due.order_channel, due.order_target, due.min_order_value, due.min_order_confirmed, due.free_delivery_over,
         due.delivery_fee, due.standing_order, due.standing_order_note, due.delivery_days, due.departments, due.lead_days,
         due.schedule_confirmed_on,
         (select sum(l.value) from lines l where l.supplier = due.name and l.need and l.value is not null),
         (select count(*)::int from lines l where l.supplier = due.name and l.need and l.value is not null),
         (select m.built_at from order_sheet_snapshot_meta m where m.id = 1),
         coalesce((select jsonb_agg(l.line order by l.ord, (l.line->>'source') = 'both' desc, l.need desc, l.sort_name)
                     from lines l where l.supplier = due.name), '[]'::jsonb)
    from due
   order by due.cut_at nulls last, due.name
$$;

-- 10. owner: calendar editor list. Every regular supplier (suppliers.ad_hoc = false) with its schedule (if any) and the
-- names of the fields still missing. A schedule row whose name matches no regular supplier is listed too (orphan).
create or replace function public.order_schedule_list() returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with sc as (
    select sc.*, order_supplier_name(coalesce(sc.supplier_label, sc.supplier_key)) as sname from supplier_schedules sc),
  rows as (
    select s.name, false as orphan, x.* from suppliers s
      left join lateral (select * from sc where sc.sname = s.name order by sc.supplier_key limit 1) x on true
     where not s.ad_hoc
    union all
    select sc.sname, true, sc.* from sc where not exists (select 1 from suppliers s where s.name = sc.sname and not s.ad_hoc))
  select coalesce(jsonb_agg(jsonb_build_object(
      'supplier', r.name, 'orphan', r.orphan, 'schedule_key', r.supplier_key, 'has_schedule', r.supplier_key is not null,
      'order_days', r.order_days, 'cutoff_local', to_char(r.cutoff_local, 'HH24:MI'), 'delivery_days', r.delivery_days,
      'order_channel', r.order_channel, 'order_target', r.order_target, 'standing_order', r.standing_order,
      'standing_order_note', r.standing_order_note, 'departments', r.departments, 'schedule_confirmed_on', r.schedule_confirmed_on,
      'lead_days', r.lead_days, 'min_order_value', r.min_order_value, 'min_order_confirmed', r.min_order_confirmed,
      'notes', r.notes,
      'missing', to_jsonb(array_remove(array[
         case when r.order_days is null then 'order_days' end,
         case when r.cutoff_local is null then 'cutoff_local' end,
         case when r.order_channel is null then 'order_channel' end,
         case when r.delivery_days is null then 'delivery_days' end,
         case when r.departments is null then 'departments' end,
         case when r.schedule_confirmed_on is null then 'schedule_confirmed_on' end], null)))
    order by r.orphan, r.name), '[]'::jsonb)
    from rows r
$$;

-- 11. owner: set calendar fields for one supplier (suppliers.name). Only keys present in p_body change; a JSON null
-- clears that field. Touches only the nine ordering columns (plus key/label on a new row). Setting the same values
-- again changes nothing, so a retry is safe. Returns {http, body}.
create or replace function public.order_schedule_upsert(p_supplier text, p_body jsonb) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_name text; v_key text; v_days text[]; v_ddays text[]; v_depts text[]; v_cut time; v_ch text; v_tgt text;
  v_so boolean; v_son text; v_conf date; k text; v_err text;
  week constant text[] := array['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
begin
  if p_body is null or jsonb_typeof(p_body) <> 'object' then return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Bad request.')); end if;
  for k in select jsonb_object_keys(p_body) loop
    if k not in ('order_days', 'cutoff_local', 'delivery_days', 'order_channel', 'order_target', 'standing_order',
                 'standing_order_note', 'departments', 'schedule_confirmed_on') then
      return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Unknown field ' || k || '.'));
    end if;
  end loop;
  select s.name into v_name from suppliers s where s.name = order_supplier_name(p_supplier) and not s.ad_hoc;
  if v_name is null then return jsonb_build_object('http', 404, 'body', jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Not a regular supplier.')); end if;

  begin
    for k in select x from unnest(array['order_days', 'delivery_days', 'departments']) x where p_body ? x and jsonb_typeof(p_body->x) <> 'null' loop
      if jsonb_typeof(p_body->k) <> 'array' then raise exception 'bad'; end if;
    end loop;
    if p_body ? 'order_days' and jsonb_typeof(p_body->'order_days') = 'array' then
      select array_agg(d order by array_position(week, d)) into v_days from (select distinct jsonb_array_elements_text(p_body->'order_days') d) z;
      if not (coalesce(v_days, '{}') <@ week) then v_err := 'Order days must be Mon to Sun.'; end if;
    end if;
    if p_body ? 'delivery_days' and jsonb_typeof(p_body->'delivery_days') = 'array' then
      select array_agg(d order by array_position(week, d)) into v_ddays from (select distinct jsonb_array_elements_text(p_body->'delivery_days') d) z;
      if not (coalesce(v_ddays, '{}') <@ week) then v_err := 'Delivery days must be Mon to Sun.'; end if;
    end if;
    if p_body ? 'departments' and jsonb_typeof(p_body->'departments') = 'array' then
      select array_agg(d order by d) into v_depts from (select distinct jsonb_array_elements_text(p_body->'departments') d) z;
      if not (coalesce(v_depts, '{}') <@ array['Cafe','Garden','Gift Store','Grocer']) then v_err := 'Unknown department.'; end if;
    end if;
    if nullif(p_body->>'cutoff_local', '') is not null then
      if p_body->>'cutoff_local' !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then v_err := 'Cut-off must be a time like 13:00.'; else v_cut := (p_body->>'cutoff_local')::time; end if;
    end if;
    v_ch := nullif(btrim(coalesce(p_body->>'order_channel', '')), '');
    if v_ch is not null and v_ch not in ('ordermentum', 'portal', 'email', 'excel_form', 'phone', 'rep', 'other') then v_err := 'Unknown order method.'; end if;
    v_tgt := nullif(btrim(coalesce(p_body->>'order_target', '')), '');
    v_son := nullif(btrim(coalesce(p_body->>'standing_order_note', '')), '');
    if length(v_tgt) > 300 or length(v_son) > 300 then v_err := 'Too much text.'; end if;
    if p_body ? 'standing_order' and jsonb_typeof(p_body->'standing_order') not in ('boolean', 'null') then v_err := 'Standing order must be yes or no.'; end if;
    v_so := case when jsonb_typeof(p_body->'standing_order') = 'boolean' then (p_body->>'standing_order')::boolean end;
    if nullif(p_body->>'schedule_confirmed_on', '') is not null then
      if p_body->>'schedule_confirmed_on' !~ '^\d{4}-\d{2}-\d{2}$' then v_err := 'Confirmed date must be YYYY-MM-DD.'; else v_conf := (p_body->>'schedule_confirmed_on')::date; end if;
    end if;
  exception when others then
    v_err := 'Bad request.';
  end;
  if v_err is not null then return jsonb_build_object('http', 400, 'body', jsonb_build_object('ok', false, 'code', 'invalid', 'error', v_err)); end if;

  perform pg_advisory_xact_lock(hashtext('order_schedule:' || v_name));
  select sc.supplier_key into v_key from supplier_schedules sc
   where order_supplier_name(coalesce(sc.supplier_label, sc.supplier_key)) = v_name order by sc.supplier_key limit 1;
  if v_key is null then
    if exists (select 1 from supplier_schedules where supplier_key = v_name) then
      return jsonb_build_object('http', 409, 'body', jsonb_build_object('ok', false, 'code', 'key_taken', 'error', 'A schedule with this name points at another supplier. Fix it in the database.'));
    end if;
    insert into supplier_schedules (supplier_key, supplier_label) values (v_name, v_name);
    v_key := v_name;
  end if;
  update supplier_schedules sc set
    order_days            = case when p_body ? 'order_days' then v_days else sc.order_days end,
    cutoff_local          = case when p_body ? 'cutoff_local' then v_cut else sc.cutoff_local end,
    delivery_days         = case when p_body ? 'delivery_days' then v_ddays else sc.delivery_days end,
    order_channel         = case when p_body ? 'order_channel' then v_ch else sc.order_channel end,
    order_target          = case when p_body ? 'order_target' then v_tgt else sc.order_target end,
    standing_order        = case when p_body ? 'standing_order' then v_so else sc.standing_order end,
    standing_order_note   = case when p_body ? 'standing_order_note' then v_son else sc.standing_order_note end,
    departments           = case when p_body ? 'departments' then v_depts else sc.departments end,
    schedule_confirmed_on = case when p_body ? 'schedule_confirmed_on' then v_conf else sc.schedule_confirmed_on end
   where sc.supplier_key = v_key;
  return jsonb_build_object('http', 200, 'body', jsonb_build_object('ok', true, 'schedule',
    (select x from jsonb_array_elements(order_schedule_list()) x where x->>'supplier' = v_name and not (x->>'orphan')::boolean)));
end $$;

-- 12. delivery_app_selfcheck: also check order_% functions and the new tables/view (anchored, asserted)
do $$
declare d text := pg_get_functiondef('public.delivery_app_selfcheck()'::regprocedure); o text;
begin
  o := d;
  d := replace(d, $a$(p.proname like 'delivery\_%' or p.proname in ('invoice_line_mark_booked_from_unmatched'))$a$,
                  $a$(p.proname like 'delivery\_%' or p.proname like 'order\_%' or p.proname in ('invoice_line_mark_booked_from_unmatched'))$a$);
  if d = o then raise exception 'delivery_app_selfcheck patch 1 (order_ functions) did not apply'; end if;
  o := d;
  d := replace(d, $a$'invoice_lines','stock_ledger','ingest_unmatched')$a$,
                  $a$'invoice_lines','stock_ledger','ingest_unmatched','order_requests','order_request_ops','order_request_add_ops','v_order_requests','supplier_schedules','order_sheet_snapshot','order_sheet_snapshot_meta')$a$);
  if d = o then raise exception 'delivery_app_selfcheck patch 2 (order tables) did not apply'; end if;
  execute d;
end $$;
-- the exact post-migration definition: the rollback restores the backup only while the live function still equals it
insert into public.function_backup (label, fn_name, signature, definition)
select 'post-ordering-v1-2026-11-30', p.proname, p.oid::regprocedure::text, pg_get_functiondef(p.oid)
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace and p.prokind = 'f' and p.proname = 'delivery_app_selfcheck';

-- 13. privileges: service role only
do $$
declare f text;
begin
  for f in select p.oid::regprocedure::text from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.prokind = 'f' and p.proname like 'order\_%'
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;

-- 14. fill the snapshot once now, then every 20 minutes (own statement timeout, like refresh_grocer_supplier_products)
select public.order_sheet_refresh();
select cron.schedule('order-sheet-snapshot', '*/20 * * * *', $c$set statement_timeout = '2min'; select public.order_sheet_refresh();$c$);
