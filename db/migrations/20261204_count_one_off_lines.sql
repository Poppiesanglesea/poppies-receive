-- 4 Dec 2026 (Josh): generic invoice lines ("Sundry Fruit Sundry", "Misc …") are a different product each time.
-- Answering one in the app used to save a standing supplier_product_map row (and replay every other open
-- Sundry line onto the same product). Now such a line is booked once: a temporary map is used to book only
-- this line through ingest_invoice_line, then removed in the same transaction. Other lines stay waiting.
-- Backup label: pre-count-one-off-2026-12-04. Rollback: db/rollback/20261204_count_one_off_lines_rollback.sql

insert into function_backup (label, fn_name, signature, definition)
select 'pre-count-one-off-2026-12-04', 'delivery_count_answer', p.oid::regprocedure::text, pg_get_functiondef(p.oid)
  from pg_proc p where p.proname = 'delivery_count_answer'
   and not exists (select 1 from function_backup where label = 'pre-count-one-off-2026-12-04');

create or replace function public.delivery_is_one_off_line(p_description text)
returns boolean language sql immutable set search_path to 'public' as $$
  select coalesce(p_description, '') ~* '^\s*(sundry|sundries|misc|miscellaneous|assorted|various)\M'
$$;
revoke all on function public.delivery_is_one_off_line(text) from public, anon, authenticated;
grant execute on function public.delivery_is_one_off_line(text) to service_role;

-- Book exactly one waiting line onto a product without leaving a standing map.
create or replace function public.delivery_book_one_off(p_unmatched_id bigint, p_stock_item_id bigint, p_pack numeric)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions', 'pg_temp' as $$
declare u record; v_supplier text; v_desc text; v_map bigint; v_res text;
begin
  select * into u from ingest_unmatched where id = p_unmatched_id for update;
  if not found then return jsonb_build_object('status', 'not_found'); end if;
  if u.resolved_at is not null then return jsonb_build_object('status', 'already_resolved'); end if;
  v_supplier := canonical_supplier(btrim(u.supplier));
  v_desc := regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '');
  insert into supplier_product_map (supplier, match_text, stock_item_id, pack_grams, department, notes)
  values (v_supplier, v_desc, p_stock_item_id, p_pack, canonical_department(u.department), 'temporary one-off (delivery app)')
  returning id into v_map;
  v_res := ingest_invoice_line(u.supplier, v_desc, u.unit_price, u.invoice_date, u.qty, u.source_tag, u.unit, u.sku, u.department);
  delete from supplier_product_map where id = v_map;
  if v_res is null then return jsonb_build_object('status', 'not_booked'); end if;
  update ingest_unmatched set resolved_at = now(), resolved_stock_item_id = p_stock_item_id,
         resolved_note = 'booked once via delivery app (one-off line, no standing map)'
   where id = u.id;
  return jsonb_build_object('status', 'mapped', 'one_off', true, 'stock_item_id', p_stock_item_id, 'pack_grams', p_pack,
                            'lines_booked_with_stock', case when u.qty is null then 0 else 1 end);
end $$;
revoke all on function public.delivery_book_one_off(bigint, bigint, numeric) from public, anon, authenticated;
grant execute on function public.delivery_book_one_off(bigint, bigint, numeric) to service_role;

-- delivery_count_answer: the only change is the map step.
do $mig$
declare d text; n text;
begin
  select pg_get_functiondef('public.delivery_count_answer(bigint,bigint,numeric,text,text)'::regprocedure) into d;
  if position('delivery_book_one_off' in d) > 0 then raise notice 'already applied'; return; end if;
  n := replace(d, 'v_map := map_unmatched(u.id, p_stock_item_id, v_pack, null, null, false, null);',
     'v_map := case when delivery_is_one_off_line(u.description) then delivery_book_one_off(u.id, p_stock_item_id, v_pack)'
     || ' else map_unmatched(u.id, p_stock_item_id, v_pack, null, null, false, null) end;  -- 4 Dec 2026 one-off lines');
  if n = d then raise exception 'delivery_count_answer changed since review: map step not found'; end if;
  execute n;
end $mig$;
