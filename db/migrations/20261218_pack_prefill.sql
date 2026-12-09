-- Pack size prefill on the New stock match screen (9 Dec 2026, Josh's yes to "Build all of it").
-- Adds 'catalogue_pack' to each waiting retail line: the supplier catalogue's units per carton for the invoice line's
-- SKU, with the catalogue's per-item and per-carton cost so the page can tell whether the invoice price is for a carton
-- or for one item. The page decides what to prefill; this only supplies facts.
-- New: delivery_retail_catalogue_pack(bigint). Changed: delivery_retail_line_json gains one key (exact text replacement,
-- refused unless the live body is the md5 it was written against). Old body backed up as 'pre-pack-prefill-2026-12-09'.
-- No Edge change: /retail-lines passes the line JSON through untouched.
do $guard$ begin
  if to_regprocedure('public.delivery_retail_catalogue_pack(bigint)') is not null then
    raise exception 'pack_prefill refused: already applied';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.delivery_retail_line_json(bigint,boolean)'))
     is distinct from '7405291acd262bc852fb2821d71947cf' then
    raise exception 'pack_prefill refused: delivery_retail_line_json is not the version this was written against';
  end if;
end $guard$;

insert into function_backup (label, fn_name, signature, definition)
select 'pre-pack-prefill-2026-12-09', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p where p.oid = 'public.delivery_retail_line_json(bigint,boolean)'::regprocedure
   and not exists (select 1 from function_backup b where b.label = 'pre-pack-prefill-2026-12-09');

-- Same supplier (canonical name) and same SKU (case-insensitive, uses sci_lsku_idx). Null unless every matching
-- catalogue row agrees on one whole-number carton size from 2 to 500, so a conflict leaves the box blank.
create or replace function public.delivery_retail_catalogue_pack(p_unmatched_id bigint) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select case when count(distinct c.units_per_carton) = 1 then jsonb_build_object(
           'units_per_carton', min(c.units_per_carton)::int,
           'unit_cost_ex', (array_agg(c.unit_cost_ex_gst order by c.captured_at desc nulls last, c.id desc))[1],
           'carton_cost_ex', (array_agg(c.carton_cost_ex_gst order by c.captured_at desc nulls last, c.id desc))[1]) end
    from ingest_unmatched u
    join supplier_catalogue_items c on lower(c.sku) = lower(btrim(u.sku))
                                   and canonical_supplier(c.supplier_name) = canonical_supplier(u.supplier)
   where u.id = p_unmatched_id and nullif(btrim(u.sku), '') is not null
     and c.units_per_carton between 2 and 500 and c.units_per_carton = trunc(c.units_per_carton)
$$;
revoke all on function public.delivery_retail_catalogue_pack(bigint) from public, anon, authenticated;
do $g$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.delivery_retail_catalogue_pack(bigint) to service_role;
  end if;
end $g$;

do $do$
declare d text; old_txt text; new_txt text;
begin
  d := pg_get_functiondef('public.delivery_retail_line_json(bigint,boolean)'::regprocedure);
  old_txt := $o$    'printed_pack', delivery_retail_printed_pack(u.description),$o$;
  new_txt := $n$    'printed_pack', delivery_retail_printed_pack(u.description),
    'catalogue_pack', case when v_status = 'open' then delivery_retail_catalogue_pack(u.id) end,$n$;
  if (length(d) - length(replace(d, old_txt, ''))) / length(old_txt) <> 1 then
    raise exception 'pack_prefill refused: delivery_retail_line_json text not found exactly once';
  end if;
  execute replace(d, old_txt, new_txt);
end $do$;
