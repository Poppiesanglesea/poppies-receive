-- Roll back 20261231_label_square_price: restore the 20261220 shift_label_board and shift_label_set bodies and drop
-- shift_label_square.
-- Refuses unless the live board is exactly the body 20261231 installed. Edge order does not matter: v46 ignores
-- `square`, and v47 shows label rows as before when `square` is absent. After this, Mark printed is no longer blocked for unresolved receipts.
do $guard$ begin
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.shift_label_board()'))
     is distinct from 'a358cf5864943157827cf9effa928550' then
    raise exception 'label_square_price rollback refused: shift_label_board is not the 20261231 body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.shift_label_set(uuid,boolean,integer)'))
     is distinct from 'efb4fbea55f3257ef695590846b90dc0' then
    raise exception 'label_square_price rollback refused: shift_label_set is not the 20261231 body';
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
-- The 20261220 shift_label_set body, verbatim:
create or replace function public.shift_label_set(p_receipt uuid,p_printed boolean,p_revision integer)
returns jsonb language plpgsql security definer set search_path = pg_catalog, pg_temp as $$
declare v integer;
begin
  if p_receipt is null or p_printed is null or p_revision is null or p_revision < 0 then
    return jsonb_build_object('ok',false);
  end if;
  perform pg_advisory_xact_lock(hashtextextended('shift-label:'||p_receipt::text,0));
  if not exists (select 1 from jsonb_array_elements(public.shift_handover()->'labels_ready') x
                 where x->>'receipt_id'=p_receipt::text) then
    return jsonb_build_object('ok',false);
  end if;
  select revision into v from public.shift_label_checks where receipt_id=p_receipt;
  if coalesce(v,0) <> p_revision or (v is null and not p_printed) then
    return jsonb_build_object('ok',false);
  end if;
  insert into public.shift_label_checks(receipt_id,printed,revision) values(p_receipt,p_printed,1)
  on conflict(receipt_id) do update set printed=p_printed,revision=shift_label_checks.revision+1,changed_at=now();
  return jsonb_build_object('ok',true);
end $$;
drop function public.shift_label_square(uuid);
revoke all on function public.shift_label_board(), public.shift_label_set(uuid,boolean,integer) from public, anon, authenticated;
grant execute on function public.shift_label_board(), public.shift_label_set(uuid,boolean,integer) to service_role;

do $check$ begin
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.shift_label_board()'))
     is distinct from '4f6282e6776a4e6c2e18d9f19da60aa1' then
    raise exception 'label_square_price rollback: restored body does not match 20261220';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.shift_label_set(uuid,boolean,integer)'))
     is distinct from '09e2eeb9e5f73c04d1084655a31e4d05' then
    raise exception 'label_square_price rollback: restored shift_label_set does not match 20261220';
  end if;
end $check$;
