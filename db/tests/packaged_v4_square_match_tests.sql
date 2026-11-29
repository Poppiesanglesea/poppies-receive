-- Tests for 20261129_packaged_price_v4.sql and 20261129_square_only_match.sql.
-- Installs two functions in schema tests; each runs every case inside a sub-transaction that is ALWAYS rolled back
-- (nothing is left behind on a live database). Run:  select * from tests.packaged_price_v4_suite();
--                                                   select * from tests.square_match_suite();
create schema if not exists tests;

-- extra invoice for an existing fixture item (other supplier / date / description)
create or replace function tests.pp_invoice(p_src text, p_supplier text, p_date date, p_item bigint, p_desc text, p_qty numeric,
                                            p_price numeric, p_booked numeric, p_sku text default null)
returns text language plpgsql set search_path to 'public' as $$
begin
  insert into processed_invoices (source_id, supplier, invoice_date, processed_at, invoice_number, booked_count, department)
  values (p_src, p_supplier, p_date, now(), 'N-' || p_src, 1, 'Grocer') on conflict do nothing;
  insert into invoice_lines (source_id, line_no, supplier, booked, kind, department, description, qty, unit_price_ex_gst, stock_item_id, invoice_date, invoice_number, sku)
  values (p_src, (select coalesce(max(line_no), 0) + 1 from invoice_lines where source_id = p_src), p_supplier, true, 'invoice', 'Grocer',
          p_desc, p_qty, p_price, p_item, p_date, 'N-' || p_src, p_sku);
  insert into stock_ledger (stock_item_id, qty_base, movement_type, occurred_at, department, source, note)
  values (p_item, p_booked, 'delivery', p_date, 'Grocer', 'invoice:' || p_src, 'test');
  return p_src;
end $$;

create or replace function tests.packaged_price_v4_suite()
returns table(test text, pass boolean, detail text)
language plpgsql set search_path to 'public' as $$
declare f record; t record; c record; r jsonb; v_id bigint; v_item bigint; n int;
  cases jsonb := '[
    {"tag":"A","name":"unit price rise 10% -> price job (same margin)","shelf":3.95,"pp":2.00,"pd":"Thing 100g","pq":6,"pb":6,"cur":[{"desc":"Thing 100g","qty":6,"price":2.20,"booked":6}],"issue":"price","sugg":4.35},
    {"tag":"B","name":"chews: carton vs prior unit, booked as singles -> price_and_stock","shelf":2.95,"pp":1.73,"pd":"Chews 50g","pq":4,"pb":4,"cur":[{"desc":"Chews 12x50g","qty":2,"price":23.88,"booked":2}],"issue":"price_and_stock","sugg":3.40},
    {"tag":"C","name":"carton both times, box size only from booking, no change -> nothing","shelf":6.00,"pp":37.93,"pd":"Kombucha 250ml","pq":2,"pb":24,"cur":[{"desc":"Kombucha 250ml","qty":2,"price":37.93,"booked":24}],"issue":null},
    {"tag":"D","name":"rise under 3% -> nothing","shelf":3.95,"pp":2.00,"pd":"Thing 100g","pq":6,"pb":6,"cur":[{"desc":"Thing 100g","qty":6,"price":2.04,"booked":6}],"issue":null},
    {"tag":"E","name":"fall of 12% -> price job","shelf":3.95,"pp":2.00,"pd":"Thing 100g","pq":6,"pb":6,"cur":[{"desc":"Thing 100g","qty":6,"price":1.76,"booked":6}],"issue":"price","sugg":3.50},
    {"tag":"F","name":"3x jump, no pack info -> box_size, no price","shelf":11.90,"pp":7.20,"pd":"Butter","pq":1,"pb":1,"cur":[{"desc":"Butter","qty":1,"price":21.60,"booked":1}],"issue":"box_size"},
    {"tag":"G","name":"two box sizes on one invoice -> box_size","shelf":14.50,"pp":8.40,"pd":"Minis","pq":12,"pb":12,"cur":[{"desc":"Minis (6)","qty":1,"price":50.40,"booked":6},{"desc":"Minis (12)","qty":1,"price":100.80,"booked":12}],"issue":"box_size"},
    {"tag":"J","name":"same supplier, box size from booking, +10.8% -> price job","shelf":11.90,"pp":43.20,"pd":"Butter 250g","pq":1,"pb":6,"cur":[{"desc":"Butter 250g","qty":1,"price":47.85,"booked":6}],"issue":"price","sugg":13.20},
    {"tag":"K","name":"carton booked as singles, same cost -> stock job","shelf":2.95,"pp":1.73,"pd":"Chews 50g","pq":4,"pb":4,"cur":[{"desc":"Chews 12x50g","qty":2,"price":20.76,"booked":2}],"issue":"stock"},
    {"tag":"M","name":"several prices for one item, average +14% -> mixed_lines","shelf":3.90,"pp":2.10,"pd":"Treat","pq":10,"pb":10,"cur":[{"desc":"Treat","qty":10,"price":2.10,"booked":10},{"desc":"Treat","qty":10,"price":2.70,"booked":10}],"issue":"mixed_lines"},
    {"tag":"P","name":"200g x 6 (Carton) read as 6 per box, booked 6, no change -> nothing","shelf":11.90,"pp":7.975,"pd":"Butter 200g","pq":6,"pb":6,"cur":[{"desc":"Butter 200g x 6 (Carton)","qty":1,"price":47.85,"booked":6}],"issue":null}
  ]';
begin
  -- printed pack parser
  for c in select * from (values ('Butter - Cultured Salted Butter 200g x 6 (Carton) (Refrigerated)', 6), ('Chews 12x50g', 12),
                                 ('Classic Chewy Caramel 35g (CTN 10)', 10), ('Thing 100g', null), ('Kombucha 24 x 250ml', 24),
                                 ('Tea x 20 pack', 20), ('Sauce 2L', null)) v(d, e) loop
    test := 'pack: ' || c.d; pass := packaged_printed_pack(c.d) is not distinct from c.e;
    detail := format('got %s, want %s', packaged_printed_pack(c.d), c.e); return next;
  end loop;

  begin
    for c in select * from jsonb_array_elements(cases) x(x) loop
      select * into f from tests.pp_fixture('V4' || (c.x->>'tag'), (c.x->>'shelf')::numeric, (c.x->>'pp')::numeric, c.x->>'pd',
                                            (c.x->>'pq')::numeric, (c.x->>'pb')::numeric, c.x->'cur');
      select * into t from packaged_price_candidates_v2(f.cur_src) limit 1;
      test := c.x->>'name';
      pass := t.issue is not distinct from (c.x->>'issue')
              and (not (c.x ? 'sugg') or round(t.suggested, 2) = (c.x->>'sugg')::numeric)
              and (t.issue is null or t.issue in ('price', 'price_and_stock') or t.suggested is null);
      detail := format('issue=%s suggested=%s basis=%s cost %s->%s (%s%%)', coalesce(t.issue, 'none'), t.suggested, t.suggest_basis, t.old_unit, t.new_unit, t.cost_pct);
      return next;
    end loop;

    -- Lard Ass case: direct 5 Oct $7.20 each, Feel Good 25 Nov $47.85 for 6
    select * into f from tests.pp_fixture('V4LA', 11.90, 7.20, 'Butter - Salted Cultured', 4, 4,
                                          '[{"desc":"Lard Ass Butter - Cultured Salted Butter 200g x 6 (Carton) (Refrigerated)","qty":1,"price":47.85,"booked":6}]',
                                          false, 'Feel Good');
    update invoice_lines set supplier = 'Lard Ass' where source_id = 'TEST-PPS-V4LA-prev';
    select * into t from packaged_price_candidates_v2(f.cur_src) limit 1;
    test := 'Lard Ass: different supplier -> supplier_change, no suggested price';
    pass := t.issue = 'supplier_change' and t.suggested is null and t.prev_supplier = 'Lard Ass' and t.supplier = 'Feel Good' and t.cost_pct = 10.8;
    detail := format('issue=%s sugg=%s prev=%s now=%s pct=%s', t.issue, t.suggested, t.prev_supplier, t.supplier, t.cost_pct); return next;
    r := packaged_price_for_invoice(f.cur_src, true);
    test := 'Lard Ass: note names both suppliers and the cost share';
    pass := r->'rows'->0->>'note' like 'First delivery from Feel Good at 7.98 each (last from Lard Ass at 7.20). At this cost the shelf price leaves the cost at 73.7%';
    detail := r->'rows'->0->>'note'; return next;

    -- same-supplier history wins over a newer delivery from another supplier
    perform tests.pp_invoice('TEST-PPS-V4LA-fg1', 'Feel Good', '2026-11-10', f.item_id,
                             'Lard Ass Butter - Cultured Salted Butter 200g x 6 (Carton)', 1, 47.85, 6);
    select * into t from packaged_price_candidates_v2(f.cur_src) limit 1;
    test := 'same supplier: compared with the last Feel Good delivery -> nothing to flag';
    pass := t.issue is null; detail := format('issue=%s prev=%s', coalesce(t.issue, 'none'), t.prev_supplier); return next;

    -- suppliers alternate: a first delivery from another supplier is quiet while the shelf price still works
    select * into f from tests.pp_fixture('V4Q', 14.90, 7.20, 'Butter', 4, 4, '[{"desc":"Butter 200g x 6 (Carton)","qty":1,"price":47.85,"booked":6}]', false, 'Feel Good');
    update invoice_lines set supplier = 'Lard Ass' where source_id = 'TEST-PPS-V4Q-prev';
    select * into t from packaged_price_candidates_v2(f.cur_src) limit 1;
    test := 'supplier switch with a healthy margin (cost 59% of shelf) -> no job';
    pass := t.issue is null; detail := format('issue=%s', coalesce(t.issue, 'none')); return next;
    select * into f from tests.pp_fixture('V4QS', 14.90, 7.20, 'Butter', 4, 4, '[{"desc":"Butter 200g x 6 (Carton)","qty":1,"price":47.85,"booked":1}]', false, 'Feel Good');
    update invoice_lines set supplier = 'Lard Ass' where source_id = 'TEST-PPS-V4QS-prev';
    select * into t from packaged_price_candidates_v2(f.cur_src) limit 1;
    test := 'supplier switch, box booked as 1 -> still a stock job';
    pass := t.issue = 'stock'; detail := format('issue=%s', coalesce(t.issue, 'none')); return next;

    -- RRP: fresh list (captured after the invoice) is used; stale list is only reported
    select * into f from tests.pp_fixture('V4R1', 2.95, 1.73, 'Chews 50g', 4, 4, '[{"desc":"Chews 50g","qty":12,"price":1.99,"booked":12}]');
    insert into supplier_catalogue_items (supplier_name, source, product_name, sku, rrp_inc_gst, stock_item_id, captured_at)
    values ('TEST Packaged Supplier', 'portal', 'Chews', 'TSTRRP1', 3.50, f.item_id, '2026-11-25');
    select * into t from packaged_price_candidates_v2(f.cur_src) limit 1;
    test := 'fresh supplier RRP (list newer than invoice) -> suggested = RRP';
    pass := t.issue = 'price' and t.suggested = 3.50 and t.suggest_basis = 'supplier_rrp';
    detail := format('sugg=%s basis=%s', t.suggested, t.suggest_basis); return next;

    select * into f from tests.pp_fixture('V4R2', 2.95, 1.73, 'Chews 50g', 4, 4, '[{"desc":"Chews 50g","qty":12,"price":1.99,"booked":12}]');
    insert into supplier_catalogue_items (supplier_name, source, product_name, sku, rrp_inc_gst, stock_item_id, captured_at)
    values ('TEST Packaged Supplier', 'portal', 'Chews', 'TSTRRP2', 2.95, f.item_id, '2026-09-27');
    select * into t from packaged_price_candidates_v2(f.cur_src) limit 1;
    r := packaged_price_for_invoice(f.cur_src, true);
    test := 'stale supplier RRP -> keeps margin, RRP shown with date';
    pass := t.suggested = 3.40 and t.suggest_basis = 'same_margin' and t.rrp = 2.95
            and r->'rows'->0->>'note' like '%Last supplier RRP seen: 2.95 on 27 Sep — may be out of date.%keeps the current margin.';
    detail := r->'rows'->0->>'note'; return next;

    -- RRP matched by invoice SKU + supplier alias (catalogue says "Unique Health Products", invoice "Unique Products")
    select * into f from tests.pp_fixture('V4R3', 2.95, 1.73, 'Chews 50g', 4, 4, '[{"desc":"Chews 50g","qty":12,"price":1.99,"booked":12}]', false, 'Unique Products');
    update invoice_lines set sku = 'TSTBGR32' where source_id = f.cur_src;
    insert into supplier_catalogue_items (supplier_name, source, product_name, sku, rrp_inc_gst, captured_at)
    values ('Unique Health Products', 'portal', 'Chews', 'TSTBGR32', 3.50, '2026-11-28');
    select * into t from packaged_price_candidates_v2(f.cur_src) limit 1;
    test := 'RRP found by SKU + supplier alias'; pass := t.suggest_basis = 'supplier_rrp' and t.suggested = 3.50;
    detail := format('sugg=%s basis=%s', t.suggested, t.suggest_basis); return next;

    -- live: re-check refreshes an open job, leaves decided jobs alone, closes jobs that no longer apply
    select * into f from tests.pp_fixture('V4L', 3.95, 2.00, 'Thing', 6, 6, '[{"desc":"Thing","qty":6,"price":2.20,"booked":6}]');
    r := packaged_price_for_invoice(f.cur_src, false);
    select id into v_id from delivery_tasks where source_id = f.cur_src;
    update invoice_lines set unit_price_ex_gst = 2.40 where source_id = f.cur_src;
    r := packaged_price_for_invoice(f.cur_src, false);
    select count(*) into n from delivery_tasks where source_id = f.cur_src;
    test := 're-check: open job refreshed in place (one job, new price)';
    pass := n = 1 and (select (info->>'new')::numeric from delivery_tasks where id = v_id) = 4.75;
    detail := format('%s jobs, new=%s', n, (select info->>'new' from delivery_tasks where id = v_id)); return next;

    perform delivery_price_decide(v_id, 'keep', null, 'test');
    r := packaged_price_for_invoice(f.cur_src, false);
    test := 're-check: decided job not reopened or overwritten';
    pass := (select status from delivery_tasks where id = v_id) = 'kept'; detail := (select status from delivery_tasks where id = v_id); return next;

    select * into f from tests.pp_fixture('V4X', 3.95, 2.00, 'Thing', 6, 6, '[{"desc":"Thing","qty":6,"price":2.20,"booked":6}]');
    r := packaged_price_for_invoice(f.cur_src, false);
    select id into v_id from delivery_tasks where source_id = f.cur_src;
    update invoice_lines set unit_price_ex_gst = 2.02 where source_id = f.cur_src;
    r := packaged_price_for_invoice(f.cur_src, false);
    test := 're-check: job that no longer applies is closed';
    pass := (select status from delivery_tasks where id = v_id) = 'closed' and (r->>'closed')::int = 1;
    detail := format('status=%s closed=%s', (select status from delivery_tasks where id = v_id), r->>'closed'); return next;

    -- supplier_change job: approve without a typed price refused; keep works
    select * into f from tests.pp_fixture('V4S', 11.90, 7.20, 'Butter', 4, 4, '[{"desc":"Butter 200g x 6 (Carton)","qty":1,"price":47.85,"booked":6}]', false, 'Feel Good');
    update invoice_lines set supplier = 'Lard Ass' where source_id = 'TEST-PPS-V4S-prev';
    r := packaged_price_for_invoice(f.cur_src, false);
    select id into v_id from delivery_tasks where source_id = f.cur_src;
    r := delivery_price_decide(v_id, 'approve', null, 'test');
    test := 'supplier_change job: approve with no typed price refused'; pass := not (r->>'ok')::boolean; detail := r->>'error'; return next;
    r := delivery_price_decide(v_id, 'keep', null, 'test');
    test := 'supplier_change job: keep works'; pass := (r->>'ok')::boolean; detail := r::text; return next;

    raise exception 'tests_rollback';
  exception when others then
    if sqlerrm <> 'tests_rollback' then test := 'suite crashed'; pass := false; detail := sqlerrm; return next; end if;
  end;
end $$;

create or replace function tests.square_match_suite()
returns table(test text, pass boolean, detail text)
language plpgsql set search_path to 'public' as $$
declare u bigint; u_gift bigint; r jsonb; r2 jsonb; v_item bigint; linked bigint;
  grocer_cat text := 'PIHARO5ESXWPVSZ7IHXCFQEA'; gift_cat text := 'ILLH2J27SAY2K7FTVC3DGHBC';
begin
  begin
    -- a waiting retail line (Grocer) and one for the Gift Store
    insert into processed_invoices (source_id, supplier, invoice_date, processed_at, invoice_number, booked_count, department)
    values ('SQTEST-1', 'Forage Company', '2026-11-25', now(), 'SQ1', 0, 'Grocer'), ('SQTEST-2', 'Forage Company', '2026-11-25', now(), 'SQ2', 0, 'Gift Store');
    insert into ingest_unmatched (supplier, description, unit_price, invoice_date, qty, unit, source_tag, sku, department)
    values ('Forage Company', 'Alter Eco Total Blackout 100% 75g', 5.30, '2026-11-25', 12, 'each', 'invoice:SQTEST-1', '9345911000680', 'Grocer')
    returning id into u;
    insert into ingest_unmatched (supplier, description, unit_price, invoice_date, qty, unit, source_tag, department)
    values ('Forage Company', 'Candle', 10, '2026-11-25', 2, 'each', 'invoice:SQTEST-2', 'Gift Store') returning id into u_gift;
    -- Square: Blackout item with a linked Sea Salt and an unlinked Total; an archived one; a Gift Store one
    insert into square_variation_identity (variation_id, item_id, item_name, variation_name, upc, price, live, is_archived, reporting_category_id) values
      ('SQTESTVARTOTAL0000000001', 'SQTESTITEM1', 'Testco - Blackout', 'Total', '9345911000680', 9.90, true, false, grocer_cat),
      ('SQTESTVARSEASALT00000001', 'SQTESTITEM1', 'Testco - Blackout', 'Sea Salt', '9345911000284', 9.90, true, false, grocer_cat),
      ('SQTESTVAROLD000000000001', 'SQTESTITEM2', 'Testco Total Blackout', '', null, 9.90, true, true, grocer_cat),
      ('SQTESTVARGIFT00000000001', 'SQTESTITEM3', 'Testco Blackout Candle', '', null, 25.00, true, false, gift_cat);
    insert into stock_items (name, department, count_unit, is_active, retail_sell_price) values ('Testco - Blackout - Sea Salt', 'Grocer', 'each', true, 9.90)
    returning id into linked;
    insert into square_sync_map (stock_item_id, square_variation_id, sync_price, taxable) values (linked, 'SQTESTVARSEASALT00000001', false, true);
    insert into square_sales_map (square_variation_id, square_item_name, square_variation_name, active, retail_stock_item_id, retail_units_base)
    values ('SQTESTVARSEASALT00000001', 'Testco - Blackout', 'Sea Salt', true, linked, 1);

    test := 'department of a Square variation from its category'; pass := square_variation_department('SQTESTVARTOTAL0000000001') = 'Grocer'
      and square_variation_department('SQTESTVARGIFT00000000001') = 'Gift Store'; detail := ''; return next;

    r := delivery_retail_search(u, 'testco blackout');
    test := 'old search (live page): linked only, words in any order';
    pass := jsonb_array_length(r) = 1 and (r->0->>'stock_item_id')::bigint = linked; detail := r::text; return next;
    r := delivery_retail_search(u, 'blackout testco');
    test := 'old search: reversed word order still finds it'; pass := jsonb_array_length(r) = 1; detail := r::text; return next;

    r := delivery_retail_search_all(u, 'total blackout');
    test := 'new search: finds unlinked Square "Total" by words';
    pass := exists (select 1 from jsonb_array_elements(r) o where o->>'square_variation_id' = 'SQTESTVARTOTAL0000000001'
                      and (o->>'square_only')::boolean and o->'stock_item_id' = 'null'::jsonb and (o->>'barcode_match')::boolean);
    detail := r::text; return next;
    test := 'new search: archived Square item not offered';
    pass := not exists (select 1 from jsonb_array_elements(r) o where o->>'square_variation_id' = 'SQTESTVAROLD000000000001'); detail := ''; return next;
    r := delivery_retail_search_all(u, 'testco');
    test := 'new search: linked first, then unlinked; other department excluded';
    pass := (r->0->>'stock_item_id')::bigint = linked and r->1->>'square_variation_id' = 'SQTESTVARTOTAL0000000001'
            and not exists (select 1 from jsonb_array_elements(r) o where o->>'square_variation_id' = 'SQTESTVARGIFT00000000001');
    detail := r::text; return next;
    r := delivery_retail_search_all(u, '9345911000680');
    test := 'new search: finds by barcode'; pass := r @> '[{"square_variation_id":"SQTESTVARTOTAL0000000001"}]'; detail := r::text; return next;
    r := delivery_retail_search_all(u, 'x');
    test := 'new search: under 2 characters returns nothing'; pass := r = '[]'::jsonb; detail := r::text; return next;

    r := delivery_square_adopt(u, 'SQTESTVARTOTAL0000000001', 'Fern');
    v_item := (r->>'stock_item_id')::bigint;
    test := 'adopt: creates stock item + both Square links';
    pass := (r->>'ok')::boolean and (r->>'adopted')::boolean
            and exists (select 1 from stock_items where id = v_item and name = 'Testco - Blackout - Total' and department = 'Grocer' and retail_sell_price = 9.90 and is_active)
            and exists (select 1 from square_sync_map where stock_item_id = v_item and square_variation_id = 'SQTESTVARTOTAL0000000001' and not sync_price)
            and exists (select 1 from square_sales_map where retail_stock_item_id = v_item and active);
    detail := r::text; return next;
    r2 := delivery_square_adopt(u, 'SQTESTVARTOTAL0000000001', 'Fern');
    test := 'adopt: second call returns the same item (idempotent)';
    pass := (r2->>'ok')::boolean and not (r2->>'adopted')::boolean and (r2->>'stock_item_id')::bigint = v_item
            and (select count(*) from stock_items where name = 'Testco - Blackout - Total') = 1;
    detail := r2::text; return next;
    test := 'adopt: now eligible for the normal match'; pass := delivery_retail_item_eligible(u, v_item); detail := ''; return next;
    r := delivery_retail_search(u, 'total blackout');
    test := 'after adopt: old search finds it as a linked product';
    pass := r @> jsonb_build_array(jsonb_build_object('stock_item_id', v_item)); detail := r::text; return next;
    r := delivery_retail_search_all(u, 'testco total');
    test := 'after adopt: not offered twice'; pass := jsonb_array_length(r) = 1; detail := r::text; return next;

    r := delivery_square_adopt(u, 'SQTESTVARGIFT00000000001');
    test := 'adopt: other department refused'; pass := r->>'code' = 'not_eligible'; detail := r::text; return next;
    r := delivery_square_adopt(u, 'SQTESTVAROLD000000000001');
    test := 'adopt: archived refused'; pass := r->>'code' = 'not_eligible'; detail := r::text; return next;
    r := delivery_square_adopt(u, 'bad id; x');
    test := 'adopt: malformed id refused'; pass := r->>'code' = 'invalid'; detail := r::text; return next;
    r := delivery_square_adopt(-1, 'SQTESTVARTOTAL0000000001');
    test := 'adopt: unknown line refused'; pass := r->>'code' = 'not_found'; detail := r::text; return next;
    test := 'gift line: does not see Grocer products'; pass := not (delivery_retail_search_all(u_gift, 'blackout') @> '[{"square_variation_id":"SQTESTVARTOTAL0000000001"}]');
    detail := ''; return next;

    test := 'privileges: anon cannot call adopt or the new search';
    pass := not has_function_privilege('anon', 'delivery_square_adopt(bigint, text, text)', 'execute')
        and not has_function_privilege('anon', 'delivery_retail_search_all(bigint, text)', 'execute')
        and not has_function_privilege('authenticated', 'delivery_square_adopt(bigint, text, text)', 'execute')
        and has_function_privilege('service_role', 'delivery_square_adopt(bigint, text, text)', 'execute');
    detail := ''; return next;

    raise exception 'tests_rollback';
  exception when others then
    if sqlerrm <> 'tests_rollback' then test := 'suite crashed'; pass := false; detail := sqlerrm; return next; end if;
  end;
end $$;
revoke all on function tests.packaged_price_v4_suite() from public, anon, authenticated;
revoke all on function tests.square_match_suite() from public, anon, authenticated;
revoke all on function tests.pp_invoice(text, text, date, bigint, text, numeric, numeric, numeric, text) from public, anon, authenticated;
