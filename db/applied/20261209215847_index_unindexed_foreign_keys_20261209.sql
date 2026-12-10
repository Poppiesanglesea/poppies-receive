-- RECORD ONLY: applied directly to the live database as Supabase migration 20261209215847 (index_unindexed_foreign_keys_20261209).
-- Copied verbatim from supabase_migrations.schema_migrations on 10 Dec 2026. Do not re-run.

create index if not exists business_trade_references_supplier_id_fk_idx on public.business_trade_references (supplier_id);
create index if not exists customer_enquiries_order_request_id_fk_idx on public.customer_enquiries (order_request_id);
create index if not exists customer_enquiries_stock_item_id_fk_idx on public.customer_enquiries (stock_item_id);
create index if not exists delivery_receipts_staff_id_fk_idx on public.delivery_receipts (staff_id);
create index if not exists delivery_retail_answers_receipt_id_fk_idx on public.delivery_retail_answers (receipt_id);
create index if not exists delivery_retail_answers_stock_item_id_fk_idx on public.delivery_retail_answers (stock_item_id);
create index if not exists delivery_sessions_staff_id_fk_idx on public.delivery_sessions (staff_id);
create index if not exists delivery_tasks_proposal_id_fk_idx on public.delivery_tasks (proposal_id);
create index if not exists demand_period_department_fk_idx on public.demand_period (department);
create index if not exists department_category_map_department_id_fk_idx on public.department_category_map (department_id);
create index if not exists ingest_unmatched_department_fk_idx on public.ingest_unmatched (department);
create index if not exists ingest_unmatched_resolved_stock_item_id_fk_idx on public.ingest_unmatched (resolved_stock_item_id);
create index if not exists menu_price_history_menu_item_id_fk_idx on public.menu_price_history (menu_item_id);
create index if not exists order_request_add_ops_request_id_fk_idx on public.order_request_add_ops (request_id);
create index if not exists order_request_ops_request_id_fk_idx on public.order_request_ops (request_id);
create index if not exists price_apply_audit_proposal_id_fk_idx on public.price_apply_audit (proposal_id);
create index if not exists price_apply_audit_task_id_fk_idx on public.price_apply_audit (task_id);
create index if not exists price_apply_audit_op_id_fk_idx on public.price_apply_audit (op_id);
create index if not exists processed_invoices_department_fk_idx on public.processed_invoices (department);
create index if not exists retail_part_variation_price_stock_item_id_fk_idx on public.retail_part_variation_price (stock_item_id);
create index if not exists shift_notes_stock_item_id_fk_idx on public.shift_notes (stock_item_id);
create index if not exists square_categories_department_id_fk_idx on public.square_categories (department_id);
create index if not exists stock_items_department_fk_idx on public.stock_items (department);
create index if not exists stock_operation_ledger_id_fk_idx on public.stock_operation (ledger_id);
create index if not exists supplier_account_fields_fact_key_fk_idx on public.supplier_account_fields (fact_key);
create index if not exists supplier_catalogue_items_supplier_id_fk_idx on public.supplier_catalogue_items (supplier_id);
create index if not exists supplier_claim_ops_claim_id_fk_idx on public.supplier_claim_ops (claim_id);
create index if not exists xero_contact_map_department_fk_idx on public.xero_contact_map (department);
