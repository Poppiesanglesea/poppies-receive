-- Rollback for 20261202_tag_custom_price: removes the owner custom-price function. Prices already set stay as they are.
drop function if exists public.delivery_tag_custom_price(bigint, numeric, text);
