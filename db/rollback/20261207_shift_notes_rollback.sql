-- Rollback of 20261207_shift_notes.sql. Drops the functions. An empty shift_notes table is dropped; a table holding
-- notes is kept as shift_notes_archived (renamed, still service_role only), so no note is lost.
-- The private Storage bucket shift-note-photos is left in place (Supabase blocks deleting storage rows from SQL, and any
-- photos in it belong to archived notes). Remove it from the Storage dashboard if it is empty and no longer wanted.
do $rb$
begin
  if to_regclass('public.shift_notes') is null then raise exception 'shift_notes rollback: not applied'; end if;
end $rb$;

drop function if exists public.shift_notes_history(timestamptz);
drop function if exists public.shift_note_pin(bigint, boolean, text, boolean, timestamptz);
drop function if exists public.shift_note_done(bigint, text, boolean, timestamptz);
drop function if exists public.shift_note_add(uuid, text, text, text, date, bigint, text, numeric, text, text, boolean, timestamptz);
drop function if exists public.shift_notes_list(timestamptz);
drop function if exists public.shift_note_reply(integer, jsonb);
drop function if exists public.shift_note_json(public.shift_notes, date);
drop function if exists public.shift_note_hide_from(public.shift_notes);
drop function if exists public.shift_note_day(timestamptz);

do $rb$
begin
  if exists (select 1 from public.shift_notes) then
    alter table public.shift_notes rename to shift_notes_archived;
    alter index public.shift_notes_open_idx rename to shift_notes_archived_open_idx;
    alter index public.shift_notes_done_idx rename to shift_notes_archived_done_idx;
  else
    drop table public.shift_notes;
  end if;
end $rb$;
