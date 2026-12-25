-- Synthetic rows at live size for run_health_check_plan_local.sh (psql -v seed=0.1 ... -1 to 1)
truncate suppliers, processed_invoices, xero_bills, xero_contact_map, xero_bill_ack;
select setseed(:seed);
insert into suppliers select 'Supplier ' || g, case when g % 3 = 0 then array['alias ' || g] end from generate_series(1, 150) g;
insert into processed_invoices
  select g, case when g % 40 <> 0 then 'src' || g end,
         case when g % 50 = 0 then null when g % 3 = 0 then 'ALIAS ' || (3 * (1 + (random() * 4)::int)) else 'supplier  ' || (1 + (random() * 14)::int) || case when g % 7 = 0 then ' (statement)' else '' end end,
         date '2026-06-20' + (random() * 185)::int,
         case when random() < .25 then null when random() < .05 then '000' else 'INV-0' || (random() * 60)::int end, 1, 1, 0,
         case when g % 30 = 0 then 'DUPLICATE x' when g % 45 = 0 then 'STATEMENT' end, 'Cafe'
    from generate_series(1, 1290) g;
insert into xero_contact_map
  select md5('c' || g)::uuid, case when g % 9 <> 0 then case when g % 4 = 0 then 'alias ' || (3 * (1 + g % 5)) else 'Supplier ' || (1 + g % 16) end end,
         (array['stock', 'stock', 'stock', 'non_stock', 'ignore', null])[1 + g % 6], 'Cafe' from generate_series(1, 141) g;
insert into xero_bills
  select md5('b' || g)::uuid, md5('c' || (1 + (random() * 150)::int))::uuid, 'C', case when random() < .25 then null else 'inv 0' || (random() * 60)::int end,
         date '2026-06-20' + (random() * 185)::int, (array['AUTHORISED', 'PAID', 'VOIDED', null])[1 + (random() * 3)::int], 10, 11, true from generate_series(1, 1300) g;
insert into xero_bill_ack select bill_id, 'ok' from xero_bills where random() < .1;
analyze;
