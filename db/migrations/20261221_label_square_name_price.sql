-- Labels to print: show the Square item name and shelf price on each row (12 Dec 2026, Josh's ask).
-- Each label item gains `square`: one entry per new-stock line on that receipt (skipped lines left out), read from the
-- synced Square catalogue (square_variation_identity, refreshed from Square every few minutes). Nothing is guessed:
--   linked=false            -> the line has no Square variation yet
--   found=false             -> the variation id is not in the synced catalogue
--   price null              -> Square has no price above $0 for that variation
-- Who may tick a label, and the Mark printed / Undo rules, are unchanged (shift_label_set is not touched).
-- Safe with the current Edge build (v41): its allowlist drops the new field until the matching Edge build ships.
create or replace function public.shift_label_board()
returns jsonb language sql stable security definer set search_path = pg_catalog, pg_temp as $$
  with h as materialized (select public.shift_handover() as data),
  items as (
    select x.item || jsonb_build_object('revision',coalesce(c.revision,0),
             'square',coalesce((
               select jsonb_agg(jsonb_build_object(
                        'item',vi.item_name,'variation',vi.variation_name,
                        'price',case when vi.price > 0 then vi.price end,
                        'linked',l.square_variation_id is not null,'found',vi.variation_id is not null,
                        'archived',coalesce(vi.is_archived,false))
                      order by l.line_no, l.id)
                 from public.new_stock_lines l
                 left join public.square_variation_identity vi on vi.variation_id = l.square_variation_id
                where l.receipt_id = (x.item->>'receipt_id')::uuid and l.status <> 'skipped'),'[]'::jsonb)) as item,
           coalesce(c.printed,false) as printed,x.pos
    from h cross join lateral jsonb_array_elements(h.data->'labels_ready') with ordinality x(item,pos)
    left join public.shift_label_checks c on c.receipt_id=(x.item->>'receipt_id')::uuid
  )
  select data || jsonb_build_object(
    'labels_ready',coalesce((select jsonb_agg(item order by pos) from items where not printed),'[]'::jsonb),
    'labels_printed',coalesce((select jsonb_agg(item order by pos) from items where printed),'[]'::jsonb))
  from h
$$;
revoke all on function public.shift_label_board() from public,anon,authenticated;
grant execute on function public.shift_label_board() to service_role;
-- Roll back: re-run the shift_label_board() definition from 20261220_shift_label_checks.sql.
