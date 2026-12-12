-- RECORD ONLY: applied directly to the live database as Supabase migration 20261209224808 (ingest_part_case_whole_units_2026_12_09).
-- Copied verbatim from supabase_migrations.schema_migrations on 10 Dec 2026. Do not re-run.

do $mig$
declare d text; n text;
begin
  d := pg_get_functiondef('public.ingest_invoice_line(text,text,numeric,date,numeric,text,text,text,text)'::regprocedure);
  if position('v_whole' in d) > 0 then raise notice 'already patched'; return; end if;
  n := replace(d, 'v_match_id bigint; v_top_id bigint; v_top_eff date;',
                  'v_match_id bigint; v_top_id bigint; v_top_eff date;
  v_whole numeric; v_rounded text := '''';');
  n := replace(n, E'    v_dq := p_qty*v_pack_grams;\n',
E'    v_dq := p_qty*v_pack_grams;
    -- 9 Dec 2026 (Josh, Bio Living 710332): a part-carton printed as a 2-dp case fraction
    -- (0.33 / 0.66 / 0.16 of a 6 or 12) books the whole units the supplier sent, not 3.96 or 1.92.
    -- Only for each-counted items, a count pack > 1, and only when the whole number reproduces the
    -- printed fraction exactly (truncated or rounded to 2 dp). Weights (kg lines) never qualify.
    if p_qty <> trunc(p_qty) and v_pack_grams > 1 and exists (
         select 1 from stock_items si where si.id = m.stock_item_id
            and si.count_unit = ''each'' and coalesce(si.grams_per_count_unit,1) = 1) then
      v_whole := round(v_dq);
      if v_whole <> 0 and (trunc(v_whole / v_pack_grams, 2) = p_qty or round(v_whole / v_pack_grams, 2) = p_qty) then
        v_rounded := '' [part-case: ''||v_dq||'' booked as ''||v_whole||'']'';
        v_dq := v_whole;
      end if;
    end if;
');
  n := replace(n, $r$['||v_resolved_by||']',$r$, $r$['||v_resolved_by||']'||v_rounded,$r$);
  if n = d or position('v_rounded,' in n) = 0 or position('booked as' in n) = 0 or position('v_whole numeric' in n) = 0 then
    raise exception 'patch anchors not found';
  end if;
  execute n;
end $mig$;
