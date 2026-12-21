-- Live nightly_close, read 22 Dec 2026 (before 20270122). Used by health_check_load_local.sql only.
CREATE OR REPLACE FUNCTION public.nightly_close()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'extensions', 'pg_temp'
AS $function$
declare v_sweep jsonb; v_scan jsonb; v_menu int; v_health int; v_note text; v_guard jsonb; v_bread jsonb; v_age jsonb;
begin
  v_sweep := sweep_unmatched_mappable(false);
  begin v_bread := bread_writeoff(3, false); exception when others then v_bread := jsonb_build_object('error', left(sqlerrm,200)); end;
  begin v_age := produce_retail_age_out(false); exception when others then v_age := jsonb_build_object('error', left(sqlerrm,200)); end;
  begin v_guard := sync_guard(false); exception when others then v_guard := jsonb_build_object('error', left(sqlerrm,200)); end;
  v_scan := price_rules_scan(false);
  v_menu := snapshot_menu_margin();
  insert into pipeline_health_log (check_name, status, metric, detail)
  select check_name, status, metric, detail from v_pipeline_health;
  get diagnostics v_health = row_count;

  v_note := format('NIGHTLY_CLOSE sweep booked=%s price_only=%s stuck=%s | bread written off=%s%s | produce aged to kitchen=%s%s | sync guard inv_on=%s price_src=%s STALE_MAPS=%s SPLIT_MAPS=%s unlinked_stocked=%s%s | pricing applied=%s queued=%s forced=%s failed=%s | menu margin rows=%s | health checks=%s',
                   v_sweep->>'booked_with_stock', v_sweep->>'price_only_no_qty', v_sweep->>'stuck',
                   coalesce(v_bread->>'loaves','-'), case when v_bread ? 'error' then ' BREAD_ERROR' else '' end,
                   coalesce(v_age->>'items','-'), case when v_age ? 'error' then ' AGE_OUT_ERROR' else '' end,
                   coalesce(v_guard->>'inv_enabled','-'), coalesce(v_guard->>'price_flagged','-'), coalesce(v_guard->>'stale_maps','-'),
                   coalesce(v_guard->>'split_maps','-'), coalesce(v_guard->>'unlinked_stocked','-'),
                   case when v_guard ? 'error' then ' GUARD_ERROR' else '' end,
                   v_scan->>'applied', v_scan->>'queued', v_scan->>'forced_to_approval', v_scan->>'failed', v_menu, v_health);
  insert into engine_runs (ran_at, notes) values (now(), v_note);
  return jsonb_build_object('sweep', v_sweep - 'sample', 'bread', v_bread, 'produce_age_out', v_age, 'sync_guard', v_guard - 'inv_items', 'pricing', v_scan - 'rows', 'menu_margin_rows', v_menu, 'health_rows', v_health);
end $function$;
