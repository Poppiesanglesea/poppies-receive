-- Rollback for retail_awaiting_price (30 Nov 2026): drops the read-only view. Nothing else depends on it in the
-- database; the Edge route GET /owner/awaiting-retail then answers 500 and the page shows "couldn't load" for that
-- section only (the rest of Josh's "Waiting for a price" screen keeps working).
drop view if exists public.v_retail_awaiting_price;
