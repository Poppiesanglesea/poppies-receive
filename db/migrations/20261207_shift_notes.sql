-- shift_notes — "Notes for next shift" on the staff app's Today tab (Part 1b). 5 Dec 2026.
-- STATUS: STAGED, NOT APPLIED. Apply only with Josh's yes (order: SQL, then Edge delivery-app v29, then merge).
-- Handover: docs/handover-2026-12-07-shift-notes.md
-- Tests: db/tests/run_shift_notes_local.sh (disposable PostgreSQL 16+; never production).
--
-- Never places an order, emails a supplier, changes Square, stock, prices, invoices or the ledger.
--
-- What it does
--  * shift_notes: one shared table of short notes staff leave for the next shift, read by every iPad through delivery-app.
--    Three kinds: use_soon (needs a use-by date; optional item and quantity), unfinished (an unfinished job), heads_up.
--    Optional department (Cafe, Grocer, Gift Store, Garden) and photo (private Storage bucket shift-note-photos; the
--    Edge stores it at notes/<op_id>.jpg and hands out signed links). Body 1-280 characters. Names via order_staff_ok().
--  * Clearing is worked out on read from Melbourne dates; nothing is deleted and there is no cron job:
--      use_soon   shown up to and including its use-by date, hidden from the next day;
--      heads_up   shown on the day it was added and the next 2 days, hidden from the 3rd day, unless pinned;
--      unfinished shown until someone ticks it Done.
--    A note ticked Done shows under "Done today" for the rest of that Melbourne day. Done and expired notes stay in the
--    table; Josh sees the last 30 days of them (shift_notes_history, owner key only in the Edge).
--  * Retries: every add carries an op_id (unique). A retry with the same details replays the stored note; the same
--    op_id with other details is refused (op_conflict). Done and pin are idempotent: a second Done answers
--    already_done with who did it; pin sets the value asked for.
--  * Item: the Running low search box picks a stock_items row (stock_item_id), or "Not listed?" keeps the typed words
--    (item_text). The brief named the column variation_id; the search box returns stock items, not Square variations.
--  * All functions SECURITY DEFINER, service_role only (like the claim_* functions). RLS on, no anon/authenticated access.
--    service_role may select, insert and update shift_notes, never delete or truncate it.
-- Mutations on apply: one new empty table, its indexes, seven functions, one private Storage bucket (if storage exists).
-- No existing table, row or function changes.
-- Rollback: db/rollback/20261207_shift_notes_rollback.sql

do $guard$ begin
  if to_regclass('public.shift_notes') is not null then
    raise exception 'shift_notes refused: already applied (shift_notes exists). Roll it back first to re-apply.';
  end if;
  if to_regclass('public.stock_items') is null or to_regclass('public.app_config') is null then
    raise exception 'shift_notes refused: stock_items or app_config is missing';
  end if;
  if to_regprocedure('public.order_staff_ok(text)') is null then
    raise exception 'shift_notes refused: order_staff_ok(text) (ordering_v1_01) is missing';
  end if;
end $guard$;

-- 1. table ------------------------------------------------------------------------------------------------------------
create table public.shift_notes (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('use_soon', 'unfinished', 'heads_up')),
  department text check (department is null or department in ('Cafe', 'Grocer', 'Gift Store', 'Garden')),
  body text not null check (body = btrim(body) and length(body) between 1 and 280),
  use_by date,
  stock_item_id bigint references public.stock_items(id),
  item_text text check (item_text is null or (item_text = btrim(item_text) and length(item_text) between 1 and 120)),
  qty numeric check (qty is null or (qty > 0 and qty <= 1000)),
  photo_path text check (photo_path is null or photo_path ~ '^notes/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'),
  created_by text not null check (length(created_by) between 1 and 40),
  created_at timestamptz not null default now(),
  pinned boolean not null default false,
  pinned_by text check (pinned_by is null or length(pinned_by) <= 40),
  pinned_at timestamptz,
  done_by text check (done_by is null or length(done_by) between 1 and 40),
  done_at timestamptz,
  op_id uuid not null unique,
  op_body jsonb not null,               -- the normalised add request, to tell a replay from a different reuse of op_id
  constraint shift_notes_use_by check ((kind = 'use_soon') = (use_by is not null)),
  constraint shift_notes_item_only_use_soon check (kind = 'use_soon' or (stock_item_id is null and item_text is null and qty is null)),
  constraint shift_notes_one_item check (stock_item_id is null or item_text is null),
  constraint shift_notes_pin_heads_up check (not pinned or kind = 'heads_up'),
  constraint shift_notes_done check ((done_at is null) = (done_by is null))
);
create index shift_notes_open_idx on public.shift_notes (created_at desc) where done_at is null;
create index shift_notes_done_idx on public.shift_notes (done_at desc) where done_at is not null;

alter table public.shift_notes enable row level security;
revoke all on public.shift_notes from public, anon, authenticated;

-- 2. functions --------------------------------------------------------------------------------------------------------
-- Melbourne date of a timestamp
create or replace function public.shift_note_day(p_at timestamptz) returns date
language sql immutable set search_path to 'public' as $$ select (p_at at time zone 'Australia/Melbourne')::date $$;

-- the first Melbourne day a note no longer shows (null: it shows until Done). Done notes: the day after they were done.
create or replace function public.shift_note_hide_from(n public.shift_notes) returns date
language sql stable set search_path to 'public' as $$
  select case
    when n.done_at is not null then shift_note_day(n.done_at) + 1
    when n.kind = 'use_soon' then n.use_by + 1
    when n.kind = 'heads_up' and not n.pinned then shift_note_day(n.created_at) + 3
    else null end
$$;

-- one note as JSON. state: open | done_today | done | expired (as of p_today). photo_path is for the Edge only: it is
-- swapped for a signed link and never passed on.
create or replace function public.shift_note_json(n public.shift_notes, p_today date) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('id', n.id, 'kind', n.kind, 'department', n.department, 'body', n.body, 'use_by', n.use_by,
           'stock_item_id', n.stock_item_id,
           'item', coalesce((select s.name from stock_items s where s.id = n.stock_item_id), n.item_text),
           'qty', n.qty, 'photo_path', n.photo_path, 'created_by', n.created_by, 'created_at', n.created_at,
           'pinned', n.pinned, 'done_by', n.done_by, 'done_at', n.done_at,
           'urgent', n.kind = 'use_soon' and n.done_at is null and n.use_by <= p_today,
           'hide_from', shift_note_hide_from(n),
           'state', case when n.done_at is not null then case when shift_note_day(n.done_at) = p_today then 'done_today' else 'done' end
                         when shift_note_hide_from(n) <= p_today then 'expired' else 'open' end)
$$;

create or replace function public.shift_note_reply(p_http int, p_body jsonb) returns jsonb
language sql immutable as $$ select jsonb_build_object('http', p_http, 'body', p_body) $$;

-- Today: open notes (Use soon by use-by date, then Unfinished oldest first, then Heads-ups pinned first, newest first)
-- and notes done today (latest first).
create or replace function public.shift_notes_list(p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with d as (select shift_note_day(p_now) today),
  n as (select x.* from shift_notes x, d
         where (x.done_at is null and (shift_note_hide_from(x) is null or shift_note_hide_from(x) > d.today))
            or (x.done_at is not null and shift_note_day(x.done_at) = d.today))
  select jsonb_build_object('today', d.today, 'now', p_now,
    'open', coalesce((select jsonb_agg(shift_note_json(n::shift_notes, d.today)
              order by case n.kind when 'use_soon' then 0 when 'unfinished' then 1 else 2 end,
                       n.use_by nulls last,
                       case when n.kind = 'heads_up' then not n.pinned end,
                       case when n.kind = 'heads_up' then -extract(epoch from n.created_at) else extract(epoch from n.created_at) end,
                       n.id)
             from n where n.done_at is null), '[]'::jsonb),
    'done_today', coalesce((select jsonb_agg(shift_note_json(n::shift_notes, d.today) order by n.done_at desc, n.id)
             from n where n.done_at is not null), '[]'::jsonb))
  from d
$$;

-- add a note. Returns {http, body}. Idempotent per op_id.
create or replace function public.shift_note_add(p_op_id uuid, p_kind text, p_department text, p_body text, p_use_by date,
  p_stock_item_id bigint, p_item_text text, p_qty numeric, p_photo_path text, p_by text, p_owner boolean default false,
  p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_text text := btrim(coalesce(p_body, ''));
  v_item text := nullif(btrim(coalesce(p_item_text, '')), '');
  v_dept text := nullif(btrim(coalesce(p_department, '')), '');
  v_today date := shift_note_day(p_now);
  v_op jsonb; o shift_notes; v_id bigint;
  bad constant text := 'invalid';
begin
  if p_op_id is null then return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Missing op_id.')); end if;
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Pick your name first.'));
  end if;
  v_op := jsonb_build_object('kind', p_kind, 'department', v_dept, 'body', v_text, 'use_by', p_use_by, 'stock_item_id', p_stock_item_id,
            'item_text', v_item, 'qty', p_qty, 'photo_path', p_photo_path, 'by', v_by);
  -- one call per op_id at a time, so a retry racing its original replays instead of adding twice
  perform pg_advisory_xact_lock(hashtext('shift_note_op:' || p_op_id::text));
  select * into o from shift_notes where op_id = p_op_id;
  if found then
    if o.op_body = v_op then
      return shift_note_reply(200, jsonb_build_object('ok', true, 'replayed', true, 'note', shift_note_json(o, v_today)));
    end if;
    return shift_note_reply(409, jsonb_build_object('ok', false, 'code', 'op_conflict', 'error', 'This was already sent with different details.'));
  end if;
  if p_kind is null or p_kind not in ('use_soon', 'unfinished', 'heads_up') then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Pick Use soon, Unfinished job or Heads-up.'));
  end if;
  if v_dept is not null and v_dept not in ('Cafe', 'Grocer', 'Gift Store', 'Garden') then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Unknown department.'));
  end if;
  if v_text = '' then return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Type the note first.')); end if;
  if length(v_text) > 280 then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Keep the note to 280 characters.'));
  end if;
  if p_kind = 'use_soon' then
    if p_use_by is null then return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Pick the use-by date.')); end if;
    if p_use_by < v_today then
      return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'The use-by date has passed. Pick today or later.'));
    end if;
    if p_use_by > v_today + 60 then
      return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'The use-by date can be up to 60 days away.'));
    end if;
    if p_stock_item_id is not null and v_item is not null then
      return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Pick one item.'));
    end if;
    if p_stock_item_id is not null and not exists (select 1 from stock_items where id = p_stock_item_id) then
      return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'That item was not found. Search again.'));
    end if;
    if v_item is not null and length(v_item) > 120 then
      return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'The item name is too long.'));
    end if;
    if p_qty is not null and not (p_qty > 0 and p_qty <= 1000) then
      return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Quantity can be more than 0 and up to 1000.'));
    end if;
  elsif p_use_by is not null or p_stock_item_id is not null or v_item is not null or p_qty is not null then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Use-by date, item and quantity are only for Use soon notes.'));
  end if;
  if p_photo_path is not null and p_photo_path <> 'notes/' || p_op_id::text || '.jpg' then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'The photo does not belong to this note.'));
  end if;
  insert into shift_notes (kind, department, body, use_by, stock_item_id, item_text, qty, photo_path, created_by, created_at, op_id, op_body)
  values (p_kind, v_dept, v_text, p_use_by, p_stock_item_id, v_item, p_qty, p_photo_path, v_by, p_now, p_op_id, v_op)
  returning id into v_id;
  return shift_note_reply(200, jsonb_build_object('ok', true, 'note', (select shift_note_json(x, v_today) from shift_notes x where x.id = v_id)));
end $$;

-- tick a note Done (anyone with a name). Idempotent: a note already done answers already_done with who did it.
create or replace function public.shift_note_done(p_id bigint, p_by text, p_owner boolean default false, p_now timestamptz default now())
returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_today date := shift_note_day(p_now);
  n shift_notes;
begin
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  select * into n from shift_notes where id = p_id for update;
  if not found then return shift_note_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Note not found.')); end if;
  if n.done_at is not null then
    return shift_note_reply(200, jsonb_build_object('ok', true, 'already_done', true, 'note', shift_note_json(n, v_today)));
  end if;
  update shift_notes set done_by = v_by, done_at = p_now, pinned = false where id = p_id returning * into n;
  return shift_note_reply(200, jsonb_build_object('ok', true, 'note', shift_note_json(n, v_today)));
end $$;

-- pin or unpin a Heads-up (anyone with a name). Idempotent: sets the value asked for.
create or replace function public.shift_note_pin(p_id bigint, p_pinned boolean, p_by text, p_owner boolean default false,
  p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_today date := shift_note_day(p_now);
  n shift_notes;
begin
  if p_pinned is null then return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pin or unpin?')); end if;
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  select * into n from shift_notes where id = p_id for update;
  if not found then return shift_note_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Note not found.')); end if;
  if n.kind <> 'heads_up' then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Only Heads-ups can be pinned.'));
  end if;
  if n.done_at is not null then
    return shift_note_reply(409, jsonb_build_object('ok', false, 'code', 'already_done', 'error', 'This note is already done.',
                                                    'note', shift_note_json(n, v_today)));
  end if;
  if n.pinned = p_pinned then
    return shift_note_reply(200, jsonb_build_object('ok', true, 'unchanged', true, 'note', shift_note_json(n, v_today)));
  end if;
  update shift_notes set pinned = p_pinned, pinned_by = v_by, pinned_at = p_now where id = p_id returning * into n;
  return shift_note_reply(200, jsonb_build_object('ok', true, 'note', shift_note_json(n, v_today)));
end $$;

-- Josh's history: notes no longer on Today (done before today, or expired) that left Today in the last 30 days,
-- plus today's done notes. Latest first. The Edge serves it with the owner key only.
create or replace function public.shift_notes_history(p_now timestamptz default now()) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with d as (select shift_note_day(p_now) today),
  h as (select x.* from shift_notes x, d
         where shift_note_hide_from(x) is not null
           and (x.done_at is not null or shift_note_hide_from(x) <= d.today)
           and shift_note_hide_from(x) - 1 >= d.today - 30)
  select jsonb_build_object('today', d.today, 'from', d.today - 30,
    'notes', coalesce((select jsonb_agg(shift_note_json(h::shift_notes, d.today) order by shift_note_hide_from(h::shift_notes) desc, h.id desc) from h), '[]'::jsonb))
  from d
$$;

-- 3. privileges: service_role only ------------------------------------------------------------------------------------
do $g$
declare f text;
begin
  foreach f in array array['public.shift_note_day(timestamptz)', 'public.shift_note_hide_from(public.shift_notes)',
    'public.shift_note_json(public.shift_notes,date)', 'public.shift_note_reply(integer,jsonb)', 'public.shift_notes_list(timestamptz)',
    'public.shift_note_add(uuid,text,text,text,date,bigint,text,numeric,text,text,boolean,timestamptz)',
    'public.shift_note_done(bigint,text,boolean,timestamptz)', 'public.shift_note_pin(bigint,boolean,text,boolean,timestamptz)',
    'public.shift_notes_history(timestamptz)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $g$;
do $r$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant select, insert, update on public.shift_notes to service_role;
    revoke delete, truncate on public.shift_notes from service_role;   -- notes are never deleted by the app
  end if;
end $r$;

-- 4. photo bucket: private (no public URL, no storage policies, so only service_role reaches it); JPEG up to 2 MB ------
do $b$ begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('shift-note-photos', 'shift-note-photos', false, 2097152, array['image/jpeg'])
    on conflict (id) do nothing;
  end if;
end $b$;
