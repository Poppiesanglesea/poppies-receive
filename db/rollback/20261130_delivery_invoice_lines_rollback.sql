-- Rollback for delivery_invoice_lines (30 Nov 2026): drops the read-only function. Nothing else depends on it in the
-- database; the Edge route GET /recent-deliveries/:source_id then answers 500 and the page shows "couldn't load" for
-- that delivery only (the Recent deliveries list itself keeps working).
drop function if exists public.delivery_invoice_lines(text, boolean);
