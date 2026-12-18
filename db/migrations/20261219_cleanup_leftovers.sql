-- APPLIED 19 Dec 2026 ~9:11 am Melbourne as cleanup_leftovers_20261219 (Supabase apply_migration), on Josh's yes.
-- Record only. Do not re-run. Restore anything dropped from the Supabase Pro daily backup (18/19 Dec).
-- Result: DB 464 MB -> 391 MB; forecast_snapshot 859k -> 531k rows; crons ran clean after.

-- Steps 1-2 of the 9 Dec plan were applied 9 Dec. Backup = Supabase Pro daily backup (confirm on the Backups page first).
-- 19 Dec check: all 26 tables, 16 functions, 5 views still exist; no live function, cron job or app code
-- references them or the archive schema. Added v_fs_audit (one-off audit view built only on v_fs_live_items).
-- DB 464 MB. Frees ~28 MB (public leftovers) + 44 MB (archive, 94 tables) at once; forecast prune frees
-- ~334k rows (~40 MB) for reuse.


-- STEP 3: keep 30 days of full forecast history instead of 60 (horizons 0/1/7 still kept forever)
select cron.alter_job((select jobid from cron.job where jobname = 'prune_forecast_snapshot_monthly'),
                      command := 'select public.prune_forecast_snapshot(30);');
select public.prune_forecast_snapshot(30);   -- ~254k rows today

-- STEP 4: drop dead views that only read leftover tables (0 calls since 23 Nov)
drop view if exists public.v_fs_audit, public.v_abd_var, public.v_fs_live_items, public.v_supplier_catalogue_export,
  public.v_grocer_vendor_cost_review, public.v_harvey_retail_price_plan_20260924;

-- STEP 5: drop one-off functions (no cron job or live function calls them)
drop function if exists public.engine_health_bak_20261128, public.new_stock_apply_bak_20261130,
  public.price_square_put_bak_20261128, public.produce_price_items_bak_20261128,
  public.square_set_variation_price_bak_20261128, public.fs_archive_apply, public.fs_archive_resolve_items,
  public.fs_archive_apply_0919, public.gift_archive_apply_0925, public.grocer_cat_fix_apply_20261007,
  public.gvc_apply_20260929, public.fs_catalog_load, public.fs_gst_apply, public.fs_tracking_on,
  public.produce_tiles_attach_next, public.produce_tiles_create_next;

-- STEP 6: drop leftover tables in public (none used by the app; all copied in step 0)
drop table if exists public.square_catalog_raw_20260913, public.supplier_catalogue_scan_snapshot,
  public.archived_barcode_dupe_snapshot_20260928, public.grocer_vendor_cost_plan_20260929,
  public.food_store_archive_plan_20260912, public.food_store_archive_log_20260912,
  public.food_store_archive_plan_20260919, public.food_store_archive_log_20260919,
  public.gift_store_archive_plan_20260925, public.gift_store_archive_log_20260925,
  public.fs_audit_20260924, public.fs_gst_change_20260913, public.fs_tracking_change_20260913,
  public.harvey_retail_plan_20260924, public.produce_tile_images_20260924, public.grocer_cat_fix_plan_20261007,
  public.supplier_prices_backup_20261128, public._redate_fix_20261128, public._redate_cost_before_20261128,
  public.ingest_invoice_line_backup_20261128, public.rollback_order_basis_2026_11_29,
  public.rollback_view_defs_2026_11_29, public.reorder_before_2026_11_29,
  public.supplier_schedules_backup_20261202, public.suppliers_backup_20261204, public.tmp_ff_images_20261130;

-- STEP 7: drop the whole archive schema (94 one-off backup tables, Sep-Nov)
drop schema if exists archive cascade;

