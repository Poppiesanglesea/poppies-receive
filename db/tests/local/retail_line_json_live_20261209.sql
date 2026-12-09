CREATE OR REPLACE FUNCTION public.delivery_retail_line_json(p_unmatched_id bigint, p_with_candidates boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare u ingest_unmatched; a delivery_retail_answers; v_status text; v_note text; n record; v_rs text; v_promo boolean := false;
  v_mode text := coalesce((select value from app_config where key = 'new_stock_mode'), 'dry_run');
begin
  select * into u from ingest_unmatched where id = p_unmatched_id;
  select * into a from delivery_retail_answers where unmatched_id = p_unmatched_id;
  if u.resolved_at is not null then
    v_status := 'done';
    v_note := case when a.action is null then 'Booked outside the app.' end;
  elsif a.action is null then
    v_status := 'open';
  elsif a.action = 'josh' then
    v_status := 'with_josh'; v_note := 'Sent to Josh.';
  elsif a.action = 'existing' then
    v_status := 'with_josh'; v_note := 'Matched, but the booking did not finish. Josh to check.';
  else
    select r.setup_status into v_rs from delivery_receipts r where r.id = a.receipt_id;
    select l.status, l.note into n from new_stock_lines l where l.receipt_id = a.receipt_id order by l.line_no limit 1;
    -- a plan made in test mode is never turned into a real product by itself
    v_promo := a.setup_mode = 'dry_run' and a.promoted_at is null and v_mode = 'live';
    if v_promo then
      v_status := 'with_josh'; v_note := 'Planned while product set-up was in test mode. Josh needs to approve creating it.';
    elsif n.status in ('needs_josh', 'failed', 'square_created') then
      v_status := 'with_josh'; v_note := coalesce(n.note, 'Set-up needs Josh.');
    elsif n.status = 'dry_run' or v_rs = 'dry_run' then
      v_status := 'setting_up'; v_note := 'Test mode: planned, not created in Square yet.';
    elsif n.status in ('created', 'known', 'skipped') then
      v_status := 'with_josh';
      v_note := case when n.status = 'skipped' then 'Set-up says this is not stock. Josh to check.'
                     else 'Product set up, but the invoice line did not book. Josh to check.' end;
    else
      v_status := 'setting_up'; v_note := 'Being set up.';
    end if;
  end if;
  return jsonb_build_object(
    'unmatched_id', u.id,
    'department', canonical_department(u.department),
    'needs_promotion', v_promo,
    'description', regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', ''),
    'qty', u.qty, 'unit', u.unit,
    'invoice_unit_cost_ex', round(u.unit_price, 4),
    'printed_pack', delivery_retail_printed_pack(u.description),
    'carton_code', nullif(btrim(u.sku), ''),
    'status', v_status, 'status_note', v_note,
    'answer', case when a.action is null then null else jsonb_strip_nulls(jsonb_build_object(
                'action', a.action, 'by', a.by_name, 'at', a.created_at, 'units', a.units, 'stock_item_id', a.stock_item_id,
                'name', coalesce(a.name, (select s.name from stock_items s where s.id = a.stock_item_id)),
                'barcode', a.barcode, 'no_barcode', a.no_barcode, 'reason', a.reason, 'confirmed', to_jsonb(a.confirmed))) end,
    'candidates', case when v_status = 'open' and p_with_candidates then delivery_retail_candidates(u.id) end);
end $function$
