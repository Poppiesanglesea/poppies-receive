-- Retail products waiting for a price (30 Nov 2026). STATUS: APPLIED 30 Nov 2026 (~14:20 Melbourne).
-- Josh's "Waiting for a price" screen (owner device) listed only products made by the new-stock set-up
-- (v_new_stock_awaiting_price). Retail lines are now booked against products that have no price in Square (matched
-- from invoices, adopted from Square, created at variable price), so this view lists every retail product
-- (Grocer, Gift Store, Garden; active) that had a delivery booked in the last 60 days and either:
--   * state 'no_price': its Square product is live but has no price (variable price; staff type it at the register), or
--   * state 'not_in_square': it has no Square link at all, so the app cannot tell what the register charges.
-- Square link: square_sync_map, else an active price-source square_sales_map row, else retail_part_variation_price.
-- Price: whichever Square copy is newer for that variation, the 10-minute copy (square_price_snapshot.captured_at) or
-- the overnight copy (square_variation_identity.synced_at); null there means no price. A product priced in Square
-- drops off at the next refresh.
-- Products already listed by v_new_stock_awaiting_price are left out (no double listing).
-- Read-only: creates one view, readable by service_role only (owner-rights view like v_new_stock_awaiting_price:
-- service_role cannot read the underlying tables directly in production). Changes no data, prices, Square or stock.
-- Rollback: db/rollback/20261130_retail_awaiting_price_rollback.sql
create or replace view public.v_retail_awaiting_price as
with recv as (
  select l.stock_item_id, max(l.occurred_at) as last_in
    from stock_ledger l
   where l.movement_type = 'delivery' and l.qty_base > 0 and l.occurred_at > now() - interval '60 days'
   group by l.stock_item_id),
items as (
  select s.id, s.name, s.department, r.last_in,
         coalesce(sm.square_variation_id, sl.square_variation_id, rp.square_variation_id) as variation_id
    from stock_items s
    join recv r on r.stock_item_id = s.id
    left join lateral (select m.square_variation_id from square_sync_map m
                        where m.stock_item_id = s.id order by m.square_variation_id limit 1) sm on true
    left join lateral (select m.square_variation_id from square_sales_map m
                        where m.retail_stock_item_id = s.id and m.active and m.price_source order by m.id limit 1) sl on true
    left join lateral (select p.square_variation_id from retail_part_variation_price p
                        where p.stock_item_id = s.id order by p.square_variation_id limit 1) rp on true
   where s.department in ('Grocer', 'Gift Store', 'Garden') and s.is_active and not coalesce(s.archived, false)
     and not exists (select 1 from new_stock_lines n join delivery_receipts d on d.id = n.receipt_id
                      where n.stock_item_id = s.id and n.awaiting_price and n.status in ('created', 'square_created')
                        and not d.is_fixture))
select i.id as stock_item_id, i.name, i.department,
       case when i.variation_id is null then 'not_in_square' else 'no_price' end as state,
       i.variation_id as square_variation_id, vi.item_name as square_item, nullif(vi.variation_name, '') as square_variation,
       il.supplier, il.unit_price_ex_gst as last_cost_ex, il.unit as last_unit, il.invoice_date as last_invoice_date,
       (i.last_in at time zone 'Australia/Melbourne')::date as last_delivery,
       (select (min(f.occurred_at) at time zone 'Australia/Melbourne')::date from stock_ledger f
         where f.stock_item_id = i.id and f.movement_type = 'delivery' and f.qty_base > 0) as first_delivery
  from items i
  left join square_variation_identity vi on vi.variation_id = i.variation_id
  left join square_price_snapshot ps on ps.square_variation_id = i.variation_id
  left join lateral (select x.supplier, x.unit_price_ex_gst, x.unit, x.invoice_date from invoice_lines x
                      where x.stock_item_id = i.id order by x.invoice_date desc, x.id desc limit 1) il on true
 where i.variation_id is null
    or ((vi.variation_id is not null or ps.square_variation_id is not null)
        and coalesce(vi.live, true) and not coalesce(vi.is_archived, false)
        and case when ps.square_variation_id is not null
                      and (vi.variation_id is null or ps.captured_at >= coalesce(vi.synced_at, '-infinity'::timestamptz))
                 then coalesce(ps.price_cents, 0) <= 0      -- newer copy; null = no price
                 else coalesce(vi.price, 0) <= 0 end);

revoke all on public.v_retail_awaiting_price from public, anon, authenticated;
grant select on public.v_retail_awaiting_price to service_role;
