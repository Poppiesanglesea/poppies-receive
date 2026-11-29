-- Roll back 20261129_square_only_match.sql: restore the whole-phrase delivery_retail_search (live before 29 Nov 2026).
-- delivery_retail_search_all / delivery_square_adopt / delivery_square_option / square_variation_department are left in
-- place but unused once the Edge function is rolled back (v23 -> v22). Stock items already linked through
-- delivery_square_adopt are real links to existing Square products and are kept.
create or replace function delivery_retail_search(p_unmatched_id bigint, p_q text)
returns jsonb language sql stable security definer set search_path to 'public' as $$
  select case when not delivery_retail_line_ok(p_unmatched_id) then null else
    coalesce((select jsonb_agg(delivery_retail_option(p_unmatched_id, s.id) order by s.name)
                from (select s.id, s.name from stock_items s, ingest_unmatched u
                       where u.id = p_unmatched_id and length(btrim(coalesce(p_q, ''))) >= 2
                         and s.department = canonical_department(u.department)
                         and s.name ilike '%' || replace(replace(btrim(p_q), '%', ''), '_', '') || '%'
                         and delivery_retail_item_eligible(p_unmatched_id, s.id)
                       order by s.name limit 15) s), '[]') end
$$;
revoke all on function delivery_retail_search(bigint, text) from public, anon, authenticated;
grant execute on function delivery_retail_search(bigint, text) to service_role;
