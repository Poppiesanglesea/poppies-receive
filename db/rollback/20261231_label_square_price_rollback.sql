-- Roll back 20261231_label_square_price: restore the 20261220 shift_label_board body and drop shift_label_square.
-- Refuses unless the live board is exactly the body 20261231 installed. Edge order does not matter: v46 ignores
-- `square`, and v47 shows label rows as before when `square` is absent. Mark printed / Undo are not touched.
do $guard$ begin
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.shift_label_board()'))
     is distinct from 'b108830753e0cd895e348f9d6f6686e4' then
    raise exception 'label_square_price rollback refused: shift_label_board is not the 20261231 body';
  end if;
end $guard$;

-- The 20261220 body, verbatim:
create or replace function public.shift_label_board()
returns jsonb language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  with h as materialized (select public.shift_handover() as data),
  items as (
    select x.item || jsonb_build_object('revision',coalesce(c.revision,0)) as item,
           coalesce(c.printed,false) as printed,x.pos
    from h cross join lateral jsonb_array_elements(h.data->'labels_ready') with ordinality x(item,pos)
    left join public.shift_label_checks c on c.receipt_id=(x.item->>'receipt_id')::uuid
  )
  select data || jsonb_build_object(
    'labels_ready',coalesce((select jsonb_agg(item order by pos) from items where not printed),'[]'::jsonb),
    'labels_printed',coalesce((select jsonb_agg(item order by pos) from items where printed),'[]'::jsonb))
  from h
$$;
drop function public.shift_label_square(uuid);
revoke all on function public.shift_label_board() from public, anon, authenticated;
grant execute on function public.shift_label_board() to service_role;

do $check$ begin
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.shift_label_board()'))
     is distinct from '4f6282e6776a4e6c2e18d9f19da60aa1' then
    raise exception 'label_square_price rollback: restored body does not match 20261220';
  end if;
end $check$;
