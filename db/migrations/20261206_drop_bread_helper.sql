-- drop_bread_helper — remove the owner Dench bread order helper (Josh, 4 Dec 2026: "not going to get benefit from it").
-- STATUS: STAGED, NOT APPLIED. Codex applies it after review. Apply AFTER delivery-app v28 is deployed (v27 still calls
-- this function from GET /owner/bread-helper; after v28 nothing calls it).
-- Drops only public.bread_order_helper(text,integer,date,integer). It wrote nothing, so no data is lost.
-- Shift handover and supplier claims (same 20261205 migration) are untouched.
-- Rollback: db/rollback/20261206_drop_bread_helper_rollback.sql (recreates the function exactly as in 20261205).
-- Tests: db/tests/run_shift_claims_bread_local.sh

do $guard$ begin
  if to_regprocedure('public.bread_order_helper(text,integer,date,integer)') is null then
    raise exception 'drop_bread_helper refused: bread_order_helper is not there (already dropped, or 20261205 not applied)';
  end if;
  if to_regprocedure('public.shift_handover(timestamptz)') is null or to_regclass('public.supplier_claims') is null then
    raise exception 'drop_bread_helper refused: 20261205_shift_claims_bread is not fully applied';
  end if;
end $guard$;

-- plain drop (no cascade): fails instead of removing anything that unexpectedly depends on it
drop function public.bread_order_helper(text, integer, date, integer);
