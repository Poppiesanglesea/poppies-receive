-- Café waiting lines in Josh's owner view (4 Dec 2026, Josh: "Make a spot for cafe items in app ... just for my app,
-- not the staff iPad"). Owner key only; staff never see these. The only writer is delivery_cafe_answer, which calls the
-- existing map_unmatched (live) after the same checks the poppies-invoice-mapping skill asks for, or closes a line as
-- not stock. Idempotent on op_id (a lost reply re-sent with the same op_id replays the stored result).
-- Rollback: db/rollback/20261204_cafe_lines_owner_01_rollback.sql

create table if not exists public.delivery_cafe_answers (
  op_id uuid primary key,
  unmatched_id bigint not null,
  action text not null check (action in ('map','not_stock')),
  body jsonb not null,
  result jsonb,
  by_name text not null default 'Josh',
  created_at timestamptz not null default now()
);
create index if not exists delivery_cafe_answers_unmatched on public.delivery_cafe_answers(unmatched_id);
alter table public.delivery_cafe_answers enable row level security;
revoke all on public.delivery_cafe_answers from anon, authenticated;
comment on table public.delivery_cafe_answers is 'Josh''s answers to café waiting invoice lines from the owner view of the staff app (cafe_lines_owner_01, 4 Dec 2026).';

-- A café line Josh can answer: open, from a café invoice (or no department at all).
create or replace function public.delivery_cafe_line_ok(p_id bigint) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select exists (select 1 from v_ingest_unmatched_open o
                  where o.id = p_id and coalesce(canonical_department(o.department), 'Cafe') = 'Cafe');
$$;

-- Item details used by the list, search and preview: unit, base size, current preferred cost per base unit,
-- and the pack the same supplier's mappings already use for this item (a hint, never a default).
create or replace function public.delivery_cafe_item_json(p_item bigint, p_supplier text) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object(
    'stock_item_id', si.id, 'name', si.name, 'department', si.department, 'category', si.category,
    'count_unit', si.count_unit, 'base_per_count_unit', si.grams_per_count_unit,
    'cost_per_count_unit', (select round(sp.pack_cost / nullif(sp.pack_grams, 0) * coalesce(si.grams_per_count_unit, 1), 4)
                              from supplier_prices sp where sp.stock_item_id = si.id and sp.is_preferred
                             order by sp.effective_from desc nulls last limit 1),
    'packs_this_supplier', (select coalesce(jsonb_agg(distinct jsonb_build_object(
                                     'match_text', m.match_text,
                                     'count_per_invoice_unit', round(m.pack_grams / nullif(si.grams_per_count_unit, 0), 4))), '[]'::jsonb)
                              from supplier_product_map m
                             where m.stock_item_id = si.id and m.pack_grams is not null
                               and canonical_supplier(m.supplier) = canonical_supplier(p_supplier)))
  from stock_items si where si.id = p_item;
$$;

create or replace function public.delivery_cafe_lines_list() returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v_cards jsonb;
begin
  with open_lines as (
         select o.id, o.supplier, o.description, o.qty, o.unit, o.unit_price, o.invoice_date, o.source_tag, o.department,
                o.unresolved_unit, s.todo, s.suggestions
           from v_ingest_unmatched_open o
           left join v_unmatched_suggestions s on s.unmatched_id = o.id
          where coalesce(canonical_department(o.department), 'Cafe') = 'Cafe'),
       done_lines as (
         select u.id, u.supplier, u.description, u.qty, u.unit, u.unit_price, u.invoice_date, u.source_tag, u.department,
                null::boolean unresolved_unit, null::text todo, null::jsonb suggestions, a.action, a.result
           from (select distinct on (unmatched_id) * from delivery_cafe_answers
                  where created_at > now() - interval '48 hours' order by unmatched_id, created_at desc) a
           join ingest_unmatched u on u.id = a.unmatched_id
          where a.result->>'ok' = 'true'),
       lines as (
         select l.id, l.supplier, l.invoice_date, l.source_tag, jsonb_build_object(
                  'id', l.id, 'status', 'open', 'description', l.description, 'qty', l.qty, 'unit', l.unit,
                  'unit_price', l.unit_price, 'department', canonical_department(l.department),
                  'needs', coalesce(l.todo, 'needs_mapping'),
                  'suggestions', coalesce((select jsonb_agg(delivery_cafe_item_json((x->>'stock_item_id')::bigint, l.supplier)
                                                            || jsonb_build_object('score', x->'score'))
                                             from jsonb_array_elements(l.suggestions) x
                                            where coalesce(x->>'department', 'Cafe') = 'Cafe'), '[]'::jsonb)) j
           from open_lines l
         union all
         select d.id, d.supplier, d.invoice_date, d.source_tag, jsonb_build_object(
                  'id', d.id, 'status', case d.action when 'map' then 'mapped' else 'not_stock' end,
                  'description', d.description, 'qty', d.qty, 'unit', d.unit, 'unit_price', d.unit_price,
                  'done', d.result)
           from done_lines d)
  select jsonb_agg(c order by c->>'invoice_date' desc, c->>'supplier') into v_cards from (
    select jsonb_build_object(
             'source_id', coalesce(p.source_id, l.source_tag),
             'supplier', canonical_supplier(coalesce(p.supplier, min(l.supplier))),
             'invoice_number', p.invoice_number,
             'invoice_date', coalesce(p.invoice_date, max(l.invoice_date)),
             'open', count(*) filter (where l.j->>'status' = 'open'),
             'lines', jsonb_agg(l.j order by l.id)) c
      from lines l
      left join processed_invoices p on 'invoice:' || p.source_id = l.source_tag
     group by p.source_id, p.supplier, p.invoice_number, p.invoice_date, l.source_tag,
              case when p.source_id is null then canonical_supplier(l.supplier) end) z;
  return jsonb_build_object('cards', coalesce(v_cards, '[]'::jsonb));
end $$;

-- Search café stock items (and items with no department) by name.
create or replace function public.delivery_cafe_search(p_unmatched_id bigint, p_q text) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v_sup text; v_q text := btrim(coalesce(p_q, ''));
begin
  if not delivery_cafe_line_ok(p_unmatched_id) then return null; end if;
  select supplier into v_sup from ingest_unmatched where id = p_unmatched_id;
  if length(v_q) < 2 then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(delivery_cafe_item_json(si.id, v_sup) order by si.name)
                     from (select id, name from stock_items
                            where not coalesce(archived, false) and coalesce(department, 'Cafe') = 'Cafe'
                              and name ilike '%' || replace(replace(v_q, '%', ''), '_', '') || '%'
                            order by name limit 25) si), '[]'::jsonb);
end $$;

-- Checks shared by preview and the live answer. Returns the map_unmatched dry run plus Josh-facing warnings.
create or replace function public.delivery_cafe_check(p_unmatched_id bigint, p_body jsonb) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare u record; si record; v_count numeric; v_pack numeric; v_match text; v_dry jsonb; v_warn text[] := '{}';
  v_cost_now numeric; v_cost_new numeric;
begin
  if not delivery_cafe_line_ok(p_unmatched_id) then
    return jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'This line is no longer waiting.');
  end if;
  select * into u from ingest_unmatched where id = p_unmatched_id;
  select * into si from stock_items where id = (p_body->>'stock_item_id')::bigint and not coalesce(archived, false);
  if si.id is null then return jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick the item.'); end if;
  v_count := (p_body->>'count_per_invoice_unit')::numeric;
  if v_count is null or v_count <= 0 or v_count > 100000 then
    return jsonb_build_object('ok', false, 'code', 'invalid', 'error',
      format('Enter how many %s are in one invoice unit.', coalesce(si.count_unit, 'units')));
  end if;
  v_pack := round(v_count * coalesce(si.grams_per_count_unit, 1), 4);
  v_match := nullif(btrim(coalesce(p_body->>'match_text', '')), '');
  v_dry := map_unmatched(p_unmatched_id, si.id, v_pack, v_match, null, true, null);
  if v_dry->>'status' <> 'dry_run' then
    return jsonb_build_object('ok', false, 'code', 'invalid', 'error',
      case v_dry->>'status'
        when 'match_text_too_short' then 'The match words need at least 3 letters.'
        when 'match_text_does_not_match' then 'The match words must be part of the invoice description.'
        when 'already_resolved' then 'This line has already been sorted.'
        else 'Can''t map this line: ' || coalesce(v_dry->>'status', '?') end, 'detail', v_dry);
  end if;
  if coalesce(si.department, 'Cafe') <> 'Cafe' then v_warn := v_warn || ('This item is in ' || si.department || ', not Cafe.'); end if;
  if jsonb_array_length(coalesce(v_dry->'overlapping_mappings', '[]')) > 0 then
    v_warn := v_warn || 'Other mappings use similar words (listed below). Check it is the right item.'::text;
  end if;
  if u.qty is null then v_warn := v_warn || 'The invoice gave no quantity, so only the price will be recorded.'::text; end if;
  select sp.pack_cost / nullif(sp.pack_grams, 0) into v_cost_now from supplier_prices sp
   where sp.stock_item_id = si.id and sp.is_preferred order by sp.effective_from desc nulls last limit 1;
  v_cost_new := u.unit_price / nullif(v_pack, 0);
  if v_cost_now > 0 and v_cost_new > 0 and (v_cost_new / v_cost_now > 1.4 or v_cost_new / v_cost_now < 0.6) then
    v_warn := v_warn || format('Cost works out at $%s per %s; your current cost is $%s. Check the pack size.',
                to_char(v_cost_new * coalesce(si.grams_per_count_unit, 1), 'FM999990.00'), coalesce(si.count_unit, 'unit'),
                to_char(v_cost_now * coalesce(si.grams_per_count_unit, 1), 'FM999990.00'));
  end if;
  return jsonb_build_object('ok', true, 'stock_item_id', si.id, 'stock_item', si.name, 'count_unit', si.count_unit,
    'count_per_invoice_unit', v_count, 'pack_base', v_pack,
    'cost_per_count_unit', round(v_cost_new * coalesce(si.grams_per_count_unit, 1), 4),
    'match_text', v_dry->'would_create_map'->>'match_text',
    'would_book', v_dry->'would_book', 'overlapping_mappings', v_dry->'overlapping_mappings',
    'map_already_exists', v_dry->'map_already_exists', 'warnings', to_jsonb(v_warn));
end $$;

create or replace function public.delivery_cafe_preview(p_unmatched_id bigint, p_body jsonb) returns jsonb
language sql security definer set search_path to 'public' as $$ select delivery_cafe_check(p_unmatched_id, p_body); $$;

-- The only writer. action 'map': {stock_item_id, count_per_invoice_unit, match_text?}. action 'not_stock': {reason}.
create or replace function public.delivery_cafe_answer(p_unmatched_id bigint, p_action text, p_body jsonb, p_op_id uuid, p_by text default 'Josh')
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare v_prev jsonb; v_chk jsonb; v_res jsonb; v_reason text; u record;
begin
  select result into v_prev from delivery_cafe_answers where op_id = p_op_id;
  if found then return coalesce(v_prev, jsonb_build_object('ok', false, 'code', 'uncertain')); end if;
  perform pg_advisory_xact_lock(hashtext('delivery_cafe_answer'), p_unmatched_id::int);
  if p_action = 'map' then
    v_chk := delivery_cafe_check(p_unmatched_id, p_body);
    if not (v_chk->>'ok')::boolean then v_res := v_chk;
    else
      v_res := map_unmatched(p_unmatched_id, (v_chk->>'stock_item_id')::bigint, (v_chk->>'pack_base')::numeric,
                             v_chk->>'match_text', null, false, null);
      if v_res->>'status' = 'mapped' then
        v_res := jsonb_build_object('ok', true, 'stock_item', v_res->>'stock_item', 'map_id', v_res->'map_id',
                   'lines_booked', v_res->'lines_booked_with_stock', 'lines_price_only', v_res->'lines_price_only_no_qty',
                   'lines_still_waiting', v_res->'lines_still_unresolved', 'pack_base', v_chk->'pack_base',
                   'count_per_invoice_unit', v_chk->'count_per_invoice_unit', 'count_unit', v_chk->'count_unit');
      else
        v_res := jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Mapping didn''t go through: ' || coalesce(v_res->>'status', '?'), 'detail', v_res);
      end if;
    end if;
  elsif p_action = 'not_stock' then
    v_reason := left(btrim(coalesce(p_body->>'reason', '')), 200);
    if not delivery_cafe_line_ok(p_unmatched_id) then
      v_res := jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'This line is no longer waiting.');
    elsif v_reason = '' then
      v_res := jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Say why it isn''t stock (e.g. freight, service).');
    else
      update ingest_unmatched set resolved_at = now(),
             resolved_note = 'excluded: not stock — ' || p_by || ' (owner app, ' || to_char(now() at time zone 'Australia/Melbourne', 'DD Mon YYYY') || '): ' || v_reason
       where id = p_unmatched_id and resolved_at is null returning * into u;
      if (p_body->>'ignore_future')::boolean is true then
        select * into u from ingest_unmatched where id = p_unmatched_id;
        insert into ingest_ignore (supplier, match_text, reason)
        select canonical_supplier(u.supplier), regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', ''),
               'owner app ' || to_char(now() at time zone 'Australia/Melbourne', 'DD Mon YYYY') || ': ' || v_reason
         where not exists (select 1 from ingest_ignore i where lower(i.supplier) = lower(canonical_supplier(u.supplier))
                             and lower(i.match_text) = lower(regexp_replace(u.description, '\s*\[UNRESOLVED UNIT:[^\]]*\]$', '')));
      end if;
      v_res := jsonb_build_object('ok', true, 'not_stock', true, 'reason', v_reason,
                                  'ignore_future', coalesce((p_body->>'ignore_future')::boolean, false));
    end if;
  else
    v_res := jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Unknown action.');
  end if;
  insert into delivery_cafe_answers (op_id, unmatched_id, action, body, result, by_name)
  values (p_op_id, p_unmatched_id, case when p_action in ('map','not_stock') then p_action else 'map' end, coalesce(p_body, '{}'), v_res, p_by);
  return v_res;
end $$;

revoke all on function public.delivery_cafe_line_ok(bigint), public.delivery_cafe_item_json(bigint, text),
  public.delivery_cafe_lines_list(), public.delivery_cafe_search(bigint, text), public.delivery_cafe_check(bigint, jsonb),
  public.delivery_cafe_preview(bigint, jsonb), public.delivery_cafe_answer(bigint, text, jsonb, uuid, text) from public, anon, authenticated;
grant execute on function public.delivery_cafe_lines_list(), public.delivery_cafe_search(bigint, text),
  public.delivery_cafe_preview(bigint, jsonb), public.delivery_cafe_answer(bigint, text, jsonb, uuid, text) to service_role;
grant select, insert on public.delivery_cafe_answers to service_role;
