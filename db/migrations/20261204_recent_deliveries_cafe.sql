CREATE OR REPLACE FUNCTION public.delivery_invoice_lines(p_source_id text, p_owner boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  with l as (
    select l.*, s.name as stock_name,
           case when l.booked then 'booked'
                when exists (select 1 from ingest_unmatched u
                              where u.resolved_at is null and u.source_tag = 'invoice:' || l.source_id
                                and regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '') = l.description)
                  then 'waiting'
                else 'not_booked' end as status
      from invoice_lines l
      left join stock_items s on s.id = l.stock_item_id
     where l.source_id = p_source_id and l.department in ('Grocer', 'Gift Store', 'Garden', 'Cafe'))
  select case when not exists (select 1 from l) then null else jsonb_build_object(
    'source_id', p_source_id,
    'supplier', (select max(supplier) from l),
    'invoice_number', (select max(invoice_number) from l),
    'invoice_date', (select max(invoice_date) from l),
    'open_jobs', (select count(*) from delivery_tasks t where t.source_id = p_source_id and t.status = 'open'),
    'lines', (select jsonb_agg(
                jsonb_build_object('line_no', l.line_no, 'description', l.description, 'qty', l.qty, 'unit', l.unit,
                                   'department', l.department, 'sku', l.sku, 'status', l.status,
                                   'stock_item_id', case when l.booked then l.stock_item_id end,
                                   'stock_name', case when l.booked then l.stock_name end)
                || case when p_owner then jsonb_build_object('unit_price_ex_gst', l.unit_price_ex_gst,
                                                             'line_total_ex_gst', l.line_total_ex_gst)
                        else '{}'::jsonb end
                order by l.line_no, l.id) from l))
    || case when p_owner then jsonb_build_object('total_ex', (select sum(line_total_ex_gst) from l)) else '{}'::jsonb end
  end
$function$
;

CREATE OR REPLACE FUNCTION public.delivery_recent_list(p_month text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
with inv as (
  select l.source_id,
         max(l.supplier) supplier, max(l.invoice_number) invoice_number, max(l.invoice_date) invoice_date,
         array_agg(distinct l.department order by l.department) filter (where l.department in ('Grocer','Gift Store','Garden','Cafe')) depts,
         count(*) filter (where l.department in ('Grocer','Gift Store','Garden','Cafe')) lines,
         count(*) filter (where l.department in ('Grocer','Gift Store','Garden','Cafe') and l.booked) booked,
         count(*) filter (where l.department in ('Grocer','Gift Store','Garden','Cafe') and not l.booked and exists (
           select 1 from ingest_unmatched u where u.resolved_at is null and u.source_tag = 'invoice:' || l.source_id
              and regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '') = l.description)) waiting
    from invoice_lines l
   where l.invoice_date >= (date_trunc('month', current_date) - interval '6 months')::date
     and l.source_id is not null and l.source_id not like 'TEST%'
   group by l.source_id
  having count(*) filter (where l.department in ('Grocer','Gift Store','Garden','Cafe')) > 0
),
rows as (
  select 'invoice' kind, i.source_id id, i.supplier, i.invoice_number, i.invoice_date d, i.depts, i.lines, i.booked, i.waiting,
         (select count(*) from delivery_tasks t where t.source_id = i.source_id and t.status = 'open') open_jobs
    from inv i
  union all
  select 'photo', r.id::text, r.supplier, null, (r.created_at at time zone 'Australia/Melbourne')::date, array[r.department],
         coalesce(jsonb_array_length(r.submitted_lines), 0), null, null, 0
    from delivery_receipts r
   where not coalesce(r.is_fixture, false) and r.status <> 'cancelled' and r.origin = 'photo'
     and r.created_at >= date_trunc('month', current_date) - interval '6 months'
),
setups as (
  select t.source_id, jsonb_agg(jsonb_build_object(
           'description',coalesce(t.info->>'description','New product'),
           'setup_status', case when r.setup_status='ready' and exists
              (select 1 from v_new_stock_awaiting_price a where a.receipt_id=r.id) then 'awaiting_price'
              else r.setup_status end) order by t.id) statuses
    from delivery_tasks t join delivery_receipts r on r.source_id='count-job:'||t.id::text
   where t.kind='count' and r.origin='invoice_line' and not r.is_fixture and r.status='submitted'
   group by t.source_id),
j as (select jsonb_build_object('kind', kind, 'id', id, 'supplier', supplier, 'invoice_number', invoice_number, 'date', d,
                                'depts', to_jsonb(depts), 'lines', lines, 'booked', booked, 'waiting', waiting, 'open_jobs', open_jobs,'setups',coalesce(s.statuses,'[]'::jsonb)) o, d, depts from rows
               left join setups s on rows.kind='invoice' and rows.id=s.source_id),
month_counts as (
  select to_char(d,'YYYY-MM') m, dept, count(*) n from j
    cross join lateral unnest(depts) dept where d <= current_date-14 group by 1,2),
monthly as (
  select to_char(d,'YYYY-MM') m,count(*) n from j where d <= current_date-14 group by 1)

select case when p_month is null then jsonb_build_object(
    'recent', coalesce((select jsonb_agg(o order by d desc, o->>'supplier') from j where d > current_date - 14), '[]'::jsonb),
    'months', coalesce((select jsonb_agg(jsonb_build_object('month', z.m, 'count', z.n,'by_dept',
                              (select jsonb_object_agg(mc.dept,mc.n) from month_counts mc where mc.m=z.m and mc.dept is not null)) order by z.m desc)
                          from monthly z), '[]'::jsonb))
  else jsonb_build_object('rows', coalesce((select jsonb_agg(o order by d desc, o->>'supplier') from j
                                             where to_char(d, 'YYYY-MM') = p_month and d <= current_date - 14), '[]'::jsonb))
  end;
$function$
;
do $check$
declare l jsonb := delivery_recent_list(null); row_data jsonb; staff jsonb; owner_view jsonb;
  archive jsonb; m jsonb; expected int;
begin
  for row_data in select x from jsonb_array_elements(l->'recent') x where x->>'kind'='invoice' and x->'depts' ? 'Cafe' limit 5 loop
    staff:=delivery_invoice_lines(row_data->>'id',false); owner_view:=delivery_invoice_lines(row_data->>'id',true);
    if not exists(select 1 from jsonb_array_elements(staff->'lines') x where x->>'department'='Cafe')
      or jsonb_array_length(staff->'lines') <> (row_data->>'lines')::int
      or staff ? 'total_ex' or exists(select 1 from jsonb_array_elements(staff->'lines') x where x ?| array['unit_price_ex_gst','line_total_ex_gst'])
      or not(owner_view ? 'total_ex') then raise exception 'Cafe detail contract failed'; end if;
  end loop;
  select x into m from jsonb_array_elements(l->'months') x where x->'by_dept' ? 'Cafe' limit 1;
  if m is not null then
    archive:=delivery_recent_list(m->>'month');
    select count(*) into expected from jsonb_array_elements(archive->'rows') x where x->'depts' ? 'Cafe';
    if expected <> (m->'by_dept'->>'Cafe')::int then raise exception 'Cafe archive count mismatch'; end if;
  end if;
end $check$;
