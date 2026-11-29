-- Packaged price check: alternating suppliers are normal (29 Nov 2026, Josh: suppliers chop and change with delivery
-- days and minimum orders). Each supplier is already compared with its OWN last price; a delivery from a supplier with
-- no history for the item now raises a job only when the shelf price doesn't work at that supplier's cost
-- (cost over app_config packaged_cogs_ceiling_pct, default 70%, of the ex-GST shelf price). Box/stock mismatches still flag.
-- Exact-text patches with guards; backups 'pre-supplier-switch-quiet-2026-11-29'. No drops.
insert into app_config (key, value, note) values ('packaged_cogs_ceiling_pct', '70',
  'Packaged price check: first delivery from another supplier flags only if cost > this % of ex-GST shelf price')
on conflict (key) do nothing;

insert into function_backup (label, fn_name, signature, definition)
select 'pre-supplier-switch-quiet-2026-11-29', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p where p.oid in ('public.packaged_price_candidates_v2(text)'::regprocedure, 'public.packaged_price_for_invoice(text,boolean)'::regprocedure)
   and not exists (select 1 from function_backup b where b.label = 'pre-supplier-switch-quiet-2026-11-29' and b.fn_name = p.proname);

do $do$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('public.packaged_price_candidates_v2(text)'::regprocedure);
  if position('packaged_cogs_ceiling_pct' in d) = 0 then
    o := $o$             when switched and (chg >= 0.03 or chg <= -0.10) then 'supplier_change'$o$;
    n := $n$             -- 29 Nov: suppliers alternate; a first delivery from another supplier flags only if the shelf price doesn't work at its cost
             when switched and coalesce(booked_q, 0) <> inv_units then 'stock'
             when switched then case when cogs_now > coalesce((select nullif(value, '')::numeric from app_config where key = 'packaged_cogs_ceiling_pct'), 70) / 100.0
                                     then 'supplier_change' end$n$;
    if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'candidates_v2 changed; not applied'; end if;
    execute replace(d, o, n);
  end if;

  d := pg_get_functiondef('public.packaged_price_for_invoice(text,boolean)'::regprocedure);
  if position('shelf price leaves' in d) = 0 then
    o := $o$      when 'supplier_change' then format('Different supplier, not a price rise: %s now %s each; last from %s at %s (%s%%). Choose the supplier, or keep the price.',
                                         r.supplier, to_char(r.new_unit,'FM990.00'), r.prev_supplier, to_char(r.old_unit,'FM990.00'), r.cost_pct)$o$;
    n := $n$      when 'supplier_change' then format('First delivery from %s at %s each (last from %s at %s). At this cost the shelf price leaves the cost at %s%% of the price — check the price, or buy from %s.',
                                         r.supplier, to_char(r.new_unit,'FM990.00'), r.prev_supplier, to_char(r.old_unit,'FM990.00'), r.cogs_pct_now, r.prev_supplier)$n$;
    if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'for_invoice changed; not applied'; end if;
    execute replace(d, o, n);
  end if;
end $do$;
