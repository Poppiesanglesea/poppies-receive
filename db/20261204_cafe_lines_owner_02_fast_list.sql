-- 4 Dec 2026: the list took ~3.5 s (v_unmatched_suggestions computes trigram suggestions for every open line).
-- The list now carries no suggestions; delivery_cafe_suggest(ids) works them out for one invoice's lines when opened.
-- Rollback: re-run 20261204_cafe_lines_owner_01.sql's delivery_cafe_lines_list and drop delivery_cafe_suggest.
create or replace function public.delivery_cafe_suggest(p_ids bigint[]) returns jsonb
language sql stable security definer set search_path to 'public', 'extensions' as $$
  select coalesce(jsonb_object_agg(z.id, z.items), '{}'::jsonb) from (
    select u.id, coalesce((select jsonb_agg(delivery_cafe_item_json(c.id, u.supplier) || jsonb_build_object('score', round(c.sc::numeric, 3)) order by c.mine desc, c.sc desc)
                    from (select si.id, similarity(lower(regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '')), lower(si.name)) sc,
                                 exists (select 1 from supplier_product_map m where m.stock_item_id = si.id and canonical_supplier(m.supplier) = canonical_supplier(u.supplier)) mine
                            from stock_items si
                           where not coalesce(si.archived, false) and coalesce(si.is_active, true) and coalesce(si.department, 'Cafe') = 'Cafe'
                             and similarity(lower(regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '')), lower(si.name)) > 0.15
                           order by 3 desc, 2 desc limit 4) c), '[]'::jsonb) items
      from ingest_unmatched u where u.id = any(p_ids[1:40]) and delivery_cafe_line_ok(u.id)) z;
$$;
