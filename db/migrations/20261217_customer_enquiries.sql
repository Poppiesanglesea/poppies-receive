-- customer_enquiries — Customer enquiries on the Stock tab. 7 Dec 2026 (file dated 17 Dec, after 20261216).
-- STATUS: STAGED, NOT APPLIED. Apply only with Josh's yes. Order: this SQL, then Edge delivery-app v39, then merge.
-- Tests: db/tests/run_customer_enquiries_local.sh (disposable PostgreSQL 16+; never production).
--
-- Josh, 7 Dec: "Customer enquiry section in the stock tab. Either for an existing item order or a new item to try and
-- source. Optional name, number and notes." He accepted the suggested rules the same day:
--  * Two kinds: 'stocked' (an item we stock: picked stock item, optional quantity) and 'source' (something new to try
--    and find: words, required). Customer name, phone and notes are optional. Staff tap their name to save.
--  * Steps: open -> on_order -> arrived (call the customer) -> done, or cant_get. Any staff member (or Josh) can move
--    an enquiry to any step, back included.
--  * A 'stocked' enquiry also goes on Running low (order_request_add, unchanged), so it shows on Josh's ordering list.
--    Only the item, quantity and "Customer order" go there: never the customer's name or phone.
--  * Remove (added by mistake): the person who added it, or Josh (owner key), the same rule as notes (20261216).
--    Soft: removed_by / removed_at. Nothing is deleted.
--  * The customer's phone number is cleared 30 days after the enquiry is done, can't-get or removed
--    (customer_enquiry_clear_phones, run by customer_enquiries_list, which the Stock tab calls on every load).
-- Never places an order, emails a supplier, contacts a customer, changes Square, stock, prices, invoices or the ledger.
-- New: one table, seven functions. No existing function is replaced; order_request_add is only called (md5 checked).
-- Rollback: db/rollback/20261217_customer_enquiries_rollback.sql (refuses while any enquiry exists).

do $guard$
declare
  want constant jsonb := '{
    "order_request_add(jsonb,uuid,text)": "52575d1f5591d018559a318375d889e8",
    "order_staff_ok(text)": "447d7cf48e38e06a8fdfbaddc054185c"}';
  k text; got text;
begin
  if to_regclass('public.customer_enquiries') is not null then
    raise exception 'customer_enquiries refused: already applied';
  end if;
  for k in select jsonb_object_keys(want) loop
    select md5(prosrc) into got from pg_proc where oid = to_regprocedure('public.' || k);
    if got is distinct from want->>k then
      raise exception 'customer_enquiries refused: % is not the version this was written against (md5 %)', k, coalesce(got, 'missing');
    end if;
  end loop;
  if to_regprocedure('public.shift_note_day(timestamptz)') is null then
    raise exception 'customer_enquiries refused: shift_note_day(timestamptz) missing (needs 20261207_shift_notes)';
  end if;
end $guard$;

-- 1. table -------------------------------------------------------------------------------------------------------------
create table public.customer_enquiries (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('stocked', 'source')),
  stock_item_id bigint references public.stock_items(id),
  item_text text check (item_text is null or length(item_text) between 1 and 120),
  qty text check (qty is null or length(qty) between 1 and 20),
  customer_name text check (customer_name is null or length(customer_name) between 1 and 60),
  customer_phone text check (customer_phone is null or customer_phone ~ '^[0-9 +()-]{6,24}$'),
  note text check (note is null or length(note) between 1 and 300),
  status text not null default 'open' check (status in ('open', 'on_order', 'arrived', 'done', 'cant_get')),
  created_by text not null check (length(created_by) between 1 and 40),
  created_at timestamptz not null default now(),
  status_by text check (status_by is null or length(status_by) between 1 and 40),
  status_at timestamptz,
  order_request_id bigint references public.order_requests(id),
  removed_by text check (removed_by is null or length(removed_by) between 1 and 40),
  removed_at timestamptz,
  phone_cleared_at timestamptz,
  op_id uuid not null unique,
  op_body jsonb not null,
  constraint customer_enquiries_what check ((kind = 'stocked' and stock_item_id is not null and item_text is null)
                                            or (kind = 'source' and stock_item_id is null and item_text is not null)),
  constraint customer_enquiries_removed check ((removed_at is null) = (removed_by is null)),
  constraint customer_enquiries_status_at check ((status_at is null) = (status_by is null))
);
create index customer_enquiries_live_idx on public.customer_enquiries (status) where removed_at is null;
alter table public.customer_enquiries enable row level security;
revoke all on public.customer_enquiries from public, anon, authenticated;

-- 2. helpers -----------------------------------------------------------------------------------------------------------
create or replace function public.customer_enquiry_reply(p_http int, p_body jsonb) returns jsonb
language sql immutable set search_path to 'public' as $$
  select jsonb_build_object('http', p_http, 'body', p_body)
$$;

create or replace function public.customer_enquiry_json(e public.customer_enquiries) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('id', e.id, 'kind', e.kind, 'stock_item_id', e.stock_item_id,
           'item', coalesce((select s.name from stock_items s where s.id = e.stock_item_id), e.item_text),
           'department', (select s.department from stock_items s where s.id = e.stock_item_id),
           'qty', e.qty, 'customer_name', e.customer_name, 'customer_phone', e.customer_phone, 'note', e.note,
           'status', e.status, 'created_by', e.created_by, 'created_at', e.created_at,
           'status_by', e.status_by, 'status_at', e.status_at,
           'running_low', (select r.effective_status from v_order_requests r where r.id = e.order_request_id),
           'removed_by', e.removed_by, 'removed_at', e.removed_at)
$$;

-- phone numbers: cleared 30 days after done / can't get / removed. Returns how many were cleared.
create or replace function public.customer_enquiry_clear_phones(p_now timestamptz default now()) returns integer
language sql security definer set search_path to 'public' as $$
  with x as (
    update customer_enquiries set customer_phone = null, phone_cleared_at = p_now
     where customer_phone is not null
       and ((removed_at is not null and removed_at <= p_now - interval '30 days')
            or (status in ('done', 'cant_get') and status_at <= p_now - interval '30 days'))
    returning 1)
  select count(*)::int from x
$$;

-- 3. list (Stock tab): open ones (open, on order, arrived) and the ones finished in the last 14 days. Clears old phone
-- numbers first, so it is volatile.
create or replace function public.customer_enquiries_list(p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
begin
  perform customer_enquiry_clear_phones(p_now);
  return jsonb_build_object(
    'open', coalesce((select jsonb_agg(customer_enquiry_json(e) order by
               case e.status when 'arrived' then 0 when 'open' then 1 else 2 end, e.created_at, e.id)
             from customer_enquiries e where e.removed_at is null and e.status in ('open', 'on_order', 'arrived')), '[]'::jsonb),
    'finished', coalesce((select jsonb_agg(customer_enquiry_json(e) order by e.status_at desc, e.id desc)
             from customer_enquiries e where e.removed_at is null and e.status in ('done', 'cant_get')
              and e.status_at > p_now - interval '14 days'), '[]'::jsonb));
end $$;

-- 4. add. Idempotent per op_id: the same op_id and the same details replay the stored answer; other details are 409.
create or replace function public.customer_enquiry_add(p_op_id uuid, p_body jsonb, p_by text, p_owner boolean default false,
  p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_kind text; v_raw text; v_item bigint; v_text text; v_qty text; v_name text; v_phone text; v_note text; v_norm jsonb;
  e customer_enquiries; s record; v_req jsonb; v_req_id bigint;
  bad constant text := 'invalid';
begin
  if p_op_id is null then return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Missing op_id.')); end if;
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Pick your name first.'));
  end if;
  if p_body is null or jsonb_typeof(p_body) <> 'object' then return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Bad request.')); end if;
  v_kind := p_body->>'kind';
  if v_kind is null or v_kind not in ('stocked', 'source') then
    return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Pick Order an item we stock, or Find something new.'));
  end if;
  v_raw := p_body->>'stock_item_id';
  v_text := nullif(btrim(regexp_replace(coalesce(p_body->>'item_text', ''), '\s+', ' ', 'g')), '');
  if v_kind = 'stocked' then
    if v_raw is null or v_raw !~ '^[1-9][0-9]{0,15}$' then return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Search and tap the item.')); end if;
    if v_text is not null then return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Pick the item or type it, not both.')); end if;
    v_item := v_raw::bigint;
  else
    if v_raw is not null then return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Something new has no stock item.')); end if;
    if v_text is null then return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Type what the customer is after.')); end if;
    if length(v_text) > 120 then return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Keep what they''re after to 120 characters.')); end if;
  end if;
  v_qty := nullif(btrim(coalesce(p_body->>'qty', '')), '');
  v_name := nullif(btrim(regexp_replace(coalesce(p_body->>'customer_name', ''), '\s+', ' ', 'g')), '');
  v_phone := nullif(btrim(regexp_replace(coalesce(p_body->>'customer_phone', ''), '\s+', ' ', 'g')), '');
  v_note := nullif(btrim(coalesce(p_body->>'note', '')), '');
  if length(v_qty) > 20 then return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Keep the quantity short, like 2 or 1 box.')); end if;
  if length(v_name) > 60 then return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Keep the name to 60 characters.')); end if;
  if v_phone is not null and (v_phone !~ '^[0-9 +()-]{6,24}$' or length(regexp_replace(v_phone, '\D', '', 'g')) not between 6 and 15) then
    return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Check the phone number (numbers only).'));
  end if;
  if length(v_note) > 300 then return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Keep the notes to 300 characters.')); end if;
  v_norm := jsonb_build_object('kind', v_kind, 'stock_item_id', v_item, 'item_text', v_text, 'qty', v_qty, 'customer_name', v_name,
                               'customer_phone', v_phone, 'note', v_note, 'by', v_by);

  perform pg_advisory_xact_lock(hashtext('customer_enquiry_op:' || p_op_id::text));
  select * into e from customer_enquiries where op_id = p_op_id;
  if found then
    if e.op_body is distinct from v_norm then
      return customer_enquiry_reply(409, jsonb_build_object('ok', false, 'code', 'op_conflict', 'error', 'This enquiry was already sent with different details.'));
    end if;
    return customer_enquiry_reply(200, jsonb_build_object('ok', true, 'replayed', true, 'enquiry', customer_enquiry_json(e)));
  end if;

  if v_kind = 'stocked' then
    select * into s from stock_items where id = v_item;
    if not found or not s.is_active or s.archived then
      return customer_enquiry_reply(409, jsonb_build_object('ok', false, 'code', 'item_stale', 'error', 'That item is no longer in the list. Search again.'));
    end if;
    -- onto Running low (Josh's ordering list): item, quantity and "Customer order" only. Its op_id is derived from this
    -- one, so it can never be added twice; an item already on the list is linked, not added again.
    v_req := order_request_add(jsonb_build_object('stock_item_id', v_item, 'qty_hint', v_qty, 'note', 'Customer order'),
                               md5('customer_enquiry:' || p_op_id::text)::uuid, v_by);
    if (v_req->>'http')::int <> 200 then
      return customer_enquiry_reply(409, jsonb_build_object('ok', false, 'code', 'running_low_failed',
        'error', coalesce(v_req->'body'->>'error', 'Couldn''t add it to Running low.')));
    end if;
    v_req_id := (v_req->'body'->'request'->>'id')::bigint;
  end if;

  insert into customer_enquiries (kind, stock_item_id, item_text, qty, customer_name, customer_phone, note, created_by, created_at,
                                  order_request_id, op_id, op_body)
  values (v_kind, v_item, v_text, v_qty, v_name, v_phone, v_note, v_by, p_now, v_req_id, p_op_id, v_norm)
  returning * into e;
  perform customer_enquiry_clear_phones(p_now);
  return customer_enquiry_reply(200, jsonb_build_object('ok', true, 'enquiry', customer_enquiry_json(e),
    'running_low', case when v_req is null then null when (v_req->'body'->>'already_listed')::boolean then 'already_listed' else 'added' end));
end $$;

-- 5. move to a step. Any staff member or Josh. Setting the step it is already at answers already (safe to repeat).
create or replace function public.customer_enquiry_set_status(p_id bigint, p_status text, p_by text, p_owner boolean default false,
  p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  e customer_enquiries;
begin
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  if p_status is null or p_status not in ('open', 'on_order', 'arrived', 'done', 'cant_get') then
    return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Unknown step.'));
  end if;
  select * into e from customer_enquiries where id = p_id for update;
  if not found then return customer_enquiry_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Enquiry not found.')); end if;
  if e.removed_at is not null then
    return customer_enquiry_reply(409, jsonb_build_object('ok', false, 'code', 'removed', 'error', 'This enquiry was removed by ' || e.removed_by || '.'));
  end if;
  if e.status = p_status then
    return customer_enquiry_reply(200, jsonb_build_object('ok', true, 'already', true, 'enquiry', customer_enquiry_json(e)));
  end if;
  update customer_enquiries set status = p_status, status_by = v_by, status_at = p_now where id = p_id returning * into e;
  return customer_enquiry_reply(200, jsonb_build_object('ok', true, 'enquiry', customer_enquiry_json(e)));
end $$;

-- 6. remove (added by mistake): the person who added it, or Josh on the owner key.
create or replace function public.customer_enquiry_remove(p_id bigint, p_by text, p_owner boolean default false,
  p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  e customer_enquiries;
begin
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return customer_enquiry_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  select * into e from customer_enquiries where id = p_id for update;
  if not found then return customer_enquiry_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Enquiry not found.')); end if;
  if e.removed_at is not null then
    return customer_enquiry_reply(200, jsonb_build_object('ok', true, 'already_removed', true, 'removed_by', e.removed_by));
  end if;
  if not p_owner and v_by <> e.created_by then
    return customer_enquiry_reply(403, jsonb_build_object('ok', false, 'code', 'not_yours', 'error', 'Only ' || e.created_by || ' or Josh can remove this.'));
  end if;
  update customer_enquiries set removed_by = v_by, removed_at = p_now where id = p_id;
  return customer_enquiry_reply(200, jsonb_build_object('ok', true, 'removed_by', v_by));
end $$;

-- 7. privileges: the Edge function (service_role) only ----------------------------------------------------------------
do $g$
declare f text;
begin
  foreach f in array array['public.customer_enquiry_reply(integer,jsonb)', 'public.customer_enquiry_json(public.customer_enquiries)',
    'public.customer_enquiry_clear_phones(timestamptz)', 'public.customer_enquiries_list(timestamptz)',
    'public.customer_enquiry_add(uuid,jsonb,text,boolean,timestamptz)', 'public.customer_enquiry_set_status(bigint,text,text,boolean,timestamptz)',
    'public.customer_enquiry_remove(bigint,text,boolean,timestamptz)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if exists (select 1 from pg_roles where rolname = 'service_role') then execute format('grant execute on function %s to service_role', f); end if;
  end loop;
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant select, insert, update on public.customer_enquiries to service_role;
    revoke delete, truncate on public.customer_enquiries from service_role;
  end if;
end $g$;
