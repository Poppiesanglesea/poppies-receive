-- Tests for 20261129_ingest_printed_pack.sql. Rolled back sub-transaction. Run: select * from tests.ingest_printed_pack_suite();
create or replace function tests.ingest_printed_pack_suite()
returns table(test text, pass boolean, detail text)
language plpgsql set search_path to 'public' as $$
declare v_item bigint; c record; q numeric; note text;
begin
  begin
    insert into stock_items (name, department, count_unit, is_active, grams_per_count_unit, retail_sell_price)
    values ('TEST IPP Chews', 'Grocer', 'each', true, 1, 3.50) returning id into v_item;
    insert into supplier_product_map (sku, supplier, pack_unit, department, match_text, pack_grams, stock_item_id)
    values ('TSTIPP1', 'TEST IPP Supplier', 'unit', 'Grocer', 'TEST IPP Chews', 1, v_item);
    insert into supplier_prices (stock_item_id, supplier, pack_label, pack_grams, pack_cost, effective_from, is_preferred, needs_review, last_seen_on)
    values (v_item, 'TEST IPP Supplier', 'TEST IPP Chews 50g', 1, 1.73, '2026-10-02', true, false, '2026-10-02');
    for c in select * from (values
        ('carton line 12x50g at carton price -> 24 booked', 'TEST IPP Chews 12x50g', 23.88::numeric, 2::numeric, 24::numeric),
        ('per-unit line -> unchanged (12 booked)', 'TEST IPP Chews 50g', 1.99, 12, 12),
        ('pack printed but priced per unit -> unchanged (10 booked)', 'TEST IPP Chews 35g (CTN 10)', 1.80, 10, 10),
        ('200g x 6 (Carton) at carton price -> 6 per box', 'TEST IPP Chews 200g x 6 (Carton)', 10.50, 1, 6)) v(name, d, p, qty, want) loop
      perform ingest_invoice_line('TEST IPP Supplier', c.d, c.p, '2026-11-11', c.qty, 'invoice:TEST-IPP-' || md5(c.d), null, 'TSTIPP1', 'Grocer');
      select l.qty_base, l.note into q, note from stock_ledger l where l.source = 'invoice:TEST-IPP-' || md5(c.d) and l.stock_item_id = v_item;
      test := c.name; pass := q = c.want; detail := format('booked %s: %s', q, note); return next;
    end loop;
    raise exception 'tests_rollback';
  exception when others then
    if sqlerrm <> 'tests_rollback' then test := 'suite crashed'; pass := false; detail := sqlerrm; return next; end if;
  end;
end $$;
revoke all on function tests.ingest_printed_pack_suite() from public, anon, authenticated;
