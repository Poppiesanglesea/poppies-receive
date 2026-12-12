-- Restore the pre-inbox view and JSON shape. Revert the owner UI and Edge route first.
do $guard$ begin
 if position('Australia/Melbourne' in pg_get_viewdef('public.v_order_requests'::regclass,true))=0
    or position('expected_day' in pg_get_functiondef('public.order_request_json(bigint)'::regprocedure))=0 then
   raise exception 'Unexpected baseline';
 end if;
end $guard$;
drop function public.grocer_owner_inbox();
CREATE OR REPLACE FUNCTION public.order_request_json(p_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select jsonb_build_object('id', r.id, 'stock_item_id', r.stock_item_id, 'name', coalesce(s.name, r.free_text),
           'free_text', r.free_text, 'supplier', r.supplier, 'supplier_source', r.supplier_source,
           'department', coalesce(r.department, s.department), 'qty_hint', r.qty_hint, 'note', r.note,
           'requested_by', r.requested_by, 'requested_at', r.requested_at, 'status', r.effective_status,
           'closed_at', r.effective_closed_at, 'closed_by', r.effective_closed_by)
    from v_order_requests r left join stock_items s on s.id = r.stock_item_id
   where r.id = p_id
$function$;
create or replace view public.v_order_requests as
SELECT r.id,
    r.stock_item_id,
    r.free_text,
    r.supplier,
    r.supplier_source,
    r.department,
    r.qty_hint,
    r.note,
    r.requested_by,
    r.requested_at,
    r.status,
        CASE
            WHEN (r.status = ANY (ARRAY['open'::text, 'on_order'::text])) AND d.received_at IS NOT NULL THEN 'received'::text
            ELSE r.status
        END AS effective_status,
        CASE
            WHEN (r.status = ANY (ARRAY['open'::text, 'on_order'::text])) AND d.received_at IS NOT NULL THEN d.received_at
            ELSE r.closed_at
        END AS effective_closed_at,
        CASE
            WHEN (r.status = ANY (ARRAY['open'::text, 'on_order'::text])) AND d.received_at IS NOT NULL THEN 'delivery'::text
            ELSE r.closed_by
        END AS effective_closed_by
   FROM public.order_requests r
     LEFT JOIN LATERAL ( SELECT min(l.created_at) AS received_at
           FROM public.stock_ledger l
          WHERE r.stock_item_id IS NOT NULL AND l.stock_item_id = r.stock_item_id AND l.movement_type = 'delivery'::text AND l.qty_base > 0::numeric AND l.created_at > r.requested_at) d ON true;
