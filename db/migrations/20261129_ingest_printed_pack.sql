-- ingest_invoice_line: price-inferred pack also considers the box size printed in the description (29 Nov 2026).
-- Bug: with no unit on the line, the pack was inferred from price using only the curated pack and pack_options, so a
-- carton line ("Buderim ... Chews 12x50g", $23.88, qty 2) booked 2 units at $23.88 instead of 24 at $1.99.
-- Fix: add (printed pack x curated pack) as a candidate when the description shows a pack > 1
-- (packaged_printed_pack: "12x50g", "200g x 6 (Carton)", "(CTN 10)"...). The existing closest-to-established-unit-cost
-- rule still decides, so a per-unit line ("Chews 50g" $1.99, or "... (CTN 10)" priced per unit) is unchanged.
-- Backs up the current definition as 'pre-ingest-printed-pack-2026-11-29'; applied as an exact text replacement with a guard.
insert into function_backup (label, fn_name, signature, definition)
select 'pre-ingest-printed-pack-2026-11-29', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p where p.oid = 'public.ingest_invoice_line(text,text,numeric,date,numeric,text,text,text,text)'::regprocedure
   and not exists (select 1 from function_backup b where b.label = 'pre-ingest-printed-pack-2026-11-29');

do $do$
declare d text; old_txt text; new_txt text;
begin
  d := pg_get_functiondef('public.ingest_invoice_line(text,text,numeric,date,numeric,text,text,text,text)'::regprocedure);
  if position('packaged_printed_pack(p_description)' in d) > 0 then raise notice 'already applied'; return; end if;
  old_txt := $o$      select po.pack_grams from pack_options po where po.map_id = m.id
    ) cand$o$;
  new_txt := $n$      select po.pack_grams from pack_options po where po.map_id = m.id
      union
      -- 29 Nov 2026: the box size printed on the line ("12x50g", "200g x 6 (Carton)") times the curated pack
      select packaged_printed_pack(p_description) * coalesce(v_curated, 1)
       where coalesce(packaged_printed_pack(p_description), 1) > 1
    ) cand$n$;
  if (length(d) - length(replace(d, old_txt, ''))) / length(old_txt) <> 1 then
    raise exception 'ingest_invoice_line has changed since this migration was written; not applied';
  end if;
  execute replace(d, old_txt, new_txt);
end $do$;
