-- The existing handover remains the sole authority for which receipts can be ticked.
create table public.shift_label_checks (
  receipt_id uuid primary key,
  printed boolean not null,
  revision integer not null check (revision > 0),
  changed_at timestamptz not null default now()
);
alter table public.shift_label_checks enable row level security;
revoke all on public.shift_label_checks from public, anon, authenticated, service_role;

create function public.shift_label_board()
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

create function public.shift_label_set(p_receipt uuid,p_printed boolean,p_revision integer)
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
revoke all on function public.shift_label_board(), public.shift_label_set(uuid,boolean,integer) from public,anon,authenticated;
grant execute on function public.shift_label_board(), public.shift_label_set(uuid,boolean,integer) to service_role;
-- To roll back, restore the preceding delivery-app build. The extra table and functions are then unused.
