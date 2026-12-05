-- shift_notes_use_soon_item — a Use soon note must name its item. 5 Dec 2026 (file dated 8 Dec to sort after 20261207).
-- STATUS: STAGED, NOT APPLIED. Apply only with Josh's yes. Order: this SQL, then Edge delivery-app v31, then merge.
-- Handover: docs/handover-2026-12-08-use-soon-item-claims-entry.md
-- Tests: db/tests/run_use_soon_item_local.sh (disposable PostgreSQL 16+; never production).
--
-- Never places an order, emails a supplier, changes Square, stock, prices, invoices or the ledger.
--
-- What it changes (on top of 20261207_shift_notes, which must be applied as it is in the repo)
--  * shift_note_blank(text): true for null, empty, or only spaces/tabs/newlines, no-break and other Unicode spaces and
--    zero-width characters. Used for the note text and the typed item.
--  * shift_note_add (same signature, same {http, body} replies): for NEW Use soon notes it now needs either
--      - a picked stock item that is still active and not archived (else code item_stale), or
--      - typed words from "Not listed?" that are not blank (else code item_required).
--    Unchanged: the op_id replay check still runs first, so a retry of a note already stored replays it even if it was
--    saved before this rule (or its item has since been archived). Unfinished jobs and Heads-ups are unchanged (no
--    item allowed). A note text that is only invisible characters is now refused like a blank one.
--  * Trigger shift_notes_use_soon_item (BEFORE INSERT, and BEFORE UPDATE OF kind, stock_item_id, item_text): a Use soon
--    row with no stock item and a blank item_text is refused with check_violation, whatever writes it. Done and Pin
--    update other columns, so older Use soon notes without an item can still be ticked off; reads are unchanged.
--    (A CHECK constraint, even NOT VALID, would be re-checked on every update of an old row and block Done.)
-- Mutations on apply: one new function, one trigger function, one trigger, shift_note_add replaced. No table, row or
-- other function changes. Privileges as before: service_role only.
-- Rollback: db/rollback/20261208_shift_notes_use_soon_item_rollback.sql (puts back the 20261207 shift_note_add byte for byte)

do $guard$ begin
  if to_regclass('public.shift_notes') is null then
    raise exception 'shift_notes_use_soon_item refused: shift_notes (20261207_shift_notes) is not applied';
  end if;
  if exists (select 1 from pg_trigger where tgrelid = 'public.shift_notes'::regclass and tgname = 'shift_notes_use_soon_item') then
    raise exception 'shift_notes_use_soon_item refused: already applied. Roll it back first to re-apply.';
  end if;
  -- the shift_note_add body this replaces must be the reviewed 20261207 one (md5 of prosrc, checked live 5 Dec 2026)
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure(
        'public.shift_note_add(uuid,text,text,text,date,bigint,text,numeric,text,text,boolean,timestamptz)')) is distinct from '7b535e81dfa0a02690568c6b2204d4c0' then
    raise exception 'shift_notes_use_soon_item refused: shift_note_add is not the 20261207 version';
  end if;
end $guard$;

-- 1. blank test --------------------------------------------------------------------------------------------------------
create or replace function public.shift_note_blank(p text) returns boolean
language sql immutable set search_path to 'public' as $$
  select p is null
      or regexp_replace(p, '[[:space:]\u00a0\u1680\u180e\u2000-\u200d\u2028\u2029\u202f\u205f\u2060\u3000\ufeff]', '', 'g') = ''
$$;

-- 2. add a note (replaces the 20261207 version; only the item and blank-text rules differ) ----------------------------
create or replace function public.shift_note_add(p_op_id uuid, p_kind text, p_department text, p_body text, p_use_by date,
  p_stock_item_id bigint, p_item_text text, p_qty numeric, p_photo_path text, p_by text, p_owner boolean default false,
  p_now timestamptz default now()) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
-- use-soon-item 2026-12-08: a Use soon note needs a picked stock item or deliberate typed words (Not listed?)
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_text text := btrim(coalesce(p_body, ''));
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
  if shift_note_blank(v_text) then return shift_note_reply(400, jsonb_build_object('ok', false, 'code', bad, 'error', 'Type the note first.')); end if;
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

-- 3. database guard: a Use soon row needs an item, however it is written --------------------------------------------
create or replace function public.shift_notes_use_soon_item_ck() returns trigger
language plpgsql set search_path to 'public' as $$
begin
  if new.kind = 'use_soon' and new.stock_item_id is null and shift_note_blank(new.item_text) then
    raise exception 'shift_notes: a Use soon note needs an item (stock_item_id or typed item_text)' using errcode = 'check_violation';
  end if;
  return new;
end $$;
create trigger shift_notes_use_soon_item before insert or update of kind, stock_item_id, item_text on public.shift_notes
  for each row execute function public.shift_notes_use_soon_item_ck();

-- 4. privileges: service_role only (as 20261207) ---------------------------------------------------------------------
do $g$
declare f text;
begin
  foreach f in array array['public.shift_note_blank(text)', 'public.shift_notes_use_soon_item_ck()',
    'public.shift_note_add(uuid,text,text,text,date,bigint,text,numeric,text,text,boolean,timestamptz)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $g$;
