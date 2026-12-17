-- Rollback for 20270108_owner_attention: removes the read-only summary function. Nothing else changes.
drop function if exists public.owner_attention(timestamptz);
