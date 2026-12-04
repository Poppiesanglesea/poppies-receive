-- Rollback for 20261204_cafe_lines_owner_01.sql. Mappings already made through the café view stay (they are ordinary
-- supplier_product_map rows); this only removes the café owner functions and the answer log.
drop function if exists public.delivery_cafe_suggest(bigint[]);
drop function if exists public.delivery_cafe_answer(bigint, text, jsonb, uuid, text);
drop function if exists public.delivery_cafe_preview(bigint, jsonb);
drop function if exists public.delivery_cafe_check(bigint, jsonb);
drop function if exists public.delivery_cafe_search(bigint, text);
drop function if exists public.delivery_cafe_lines_list();
drop function if exists public.delivery_cafe_item_json(bigint, text);
drop function if exists public.delivery_cafe_line_ok(bigint);
drop table if exists public.delivery_cafe_answers;
