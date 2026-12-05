-- shift_notes_use_soon_optional_text — a Use soon note's text is optional. 5 Dec 2026 (file dated 9 Dec, after 20261208).
-- STATUS: STAGED, NOT APPLIED. Apply only with Josh's yes. Order: this SQL, then Edge delivery-app v32, then merge.
-- Handover: docs/handover-2026-12-09-use-soon-optional-text.md
-- Tests: db/tests/run_use_soon_optional_text_local.sh (disposable PostgreSQL 16+; never production).
--
-- Never places an order, emails a supplier, changes Square, stock, prices, invoices or the ledger.
--
-- Josh, 5 Dec: "it won't let me proceed without entering something into the notes section, which there may not need
-- anything if the item and date are entered".
-- What it changes (on top of 20261207_shift_notes and 20261208_shift_notes_use_soon_item, both applied)
--  * shift_notes_body_check: the text may be empty ('') for a Use soon note; Heads-up and Unfinished job still need
--    1-280 characters; every note still at most 280 and trimmed. Loosened, so every existing row still passes.
--    A Use soon note still needs its use-by date (shift_notes_use_by) and an item (trigger shift_notes_use_soon_item).
--  * shift_note_add (same signature and replies): blank text (spaces or invisible characters only) is stored as '' for
--    Use soon and refused for the other kinds ("Type the note first.", as before). Nothing else changes; the op_id
--    replay check still runs first. Non-blank text is normalised exactly as before, so earlier op_ids still replay.
-- Mutations on apply: one check constraint replaced, shift_note_add replaced. No row changes.
-- Rollback: db/rollback/20261209_shift_notes_use_soon_optional_text_rollback.sql (refuses while a Use soon note has no
-- text; puts back the 20261208 shift_note_add byte for byte and the old constraint)

do $guard$ begin
  if not exists (select 1 from pg_trigger where tgrelid = 'public.shift_notes'::regclass and tgname = 'shift_notes_use_soon_item') then
    raise exception 'shift_notes_use_soon_optional_text refused: 20261208_shift_notes_use_soon_item is not applied';
  end if;
  -- the shift_note_add body this replaces must be the 20261208 one (md5 of prosrc, checked live 5 Dec 2026)
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure(
        'public.shift_note_add(uuid,text,text,text,date,bigint,text,numeric,text,text,boolean,timestamptz)')) is distinct from '77d0657aab7d666ba9c901f22ba80c3b' then
    raise exception 'shift_notes_use_soon_optional_text refused: shift_note_add is not the 20261208 version (already applied?)';
  end if;
end $guard$;

-- 1. table: empty text allowed for Use soon only -------------------------------------------------------------------
alter table public.shift_notes drop constraint shift_notes_body_check;
alter table public.shift_notes add constraint shift_notes_body_check
  check (body = btrim(body) and length(body) <= 280 and (length(body) >= 1 or kind = 'use_soon'));

-- 2. add a note (replaces the 20261208 version; only the blank-text rule differs) ----------------------------------
create or replace function public.shift_note_add(p_op_id uuid, p_kind text, p_department text, p_body text, p_use_by date,
  p_stock_item_id bigint, p_item_text text, p_qty numeric, p_photo_path text, p_by text, p_owner boolean default false,
  p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
-- use-soon-item 2026-12-08: a Use soon note needs a picked stock item or deliberate typed words (Not listed?)
-- use-soon-optional-text 2026-12-09: a Use soon note's text is optional (its item and use-by date say enough)
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_text text := case when shift_note_blank(p_body) then '' else btrim(p_body) end;
  v_item text := case when shift_note_blank(p_item_text) then null else btrim(p_item_text) end;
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
  if v_text = '' and p_kind <> 'use_soon' then return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Type the note first.')); end if;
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
    if p_stock_item_id is null and v_item is null then
      return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'item_required',
        'error', 'Pick the item: search and tap it, or tap Not listed? to use the words you typed.'));
    end if;
    -- a stale pick: the item was removed, archived or made inactive after the search (the search lists active items only)
    if p_stock_item_id is not null and not exists (select 1 from stock_items where id = p_stock_item_id and is_active and not archived) then
      return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'item_stale',
        'error', 'That item is no longer in the list. Search again, or tap Not listed? to type it.'));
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

-- 3. privileges: service_role only (as before) ------------------------------------------------------------------
do $g$ begin
  execute 'revoke all on function public.shift_note_add(uuid,text,text,text,date,bigint,text,numeric,text,text,boolean,timestamptz) from public, anon, authenticated';
  execute 'grant execute on function public.shift_note_add(uuid,text,text,text,date,bigint,text,numeric,text,text,boolean,timestamptz) to service_role';
end $g$;
