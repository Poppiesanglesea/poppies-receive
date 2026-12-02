-- 2 Dec 2026: Josh's custom price on an open produce shelf-tag job (owner key only; the iPad has no owner key).
-- Replaces the job's worked-out price with the price Josh types, through price_propose, so the usual rules hold:
-- the old proposal and its not-yet-attempted register operations are superseded, the same tag row on the same
-- delivery reopens at the new price, and the register still changes only when staff confirm the tag.
-- Refused when: not an open apply_on_confirm tag job; not Produce; any register write already started or done.
-- Additive: no existing function changes. Rollback: db/rollback/20261202_tag_custom_price_rollback.sql
create or replace function public.delivery_tag_custom_price(p_task_id bigint, p_price numeric, p_by text default 'Josh')
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions', 'pg_temp'
as $function$
declare
  t record; q record; v_item bigint; v_price numeric; v_old numeric; v_src text; res jsonb;
begin
  select stock_item_id into v_item from delivery_tasks where id = p_task_id;
  if v_item is not null then perform price_item_lock(v_item); end if;
  select * into t from delivery_tasks where id = p_task_id for update;
  if not found or t.kind <> 'tag' then return jsonb_build_object('ok', false, 'error', 'Not a shelf-tag job.'); end if;
  if t.status <> 'open' or t.price_mode is distinct from 'apply_on_confirm' then
    return jsonb_build_object('ok', false, 'error', 'This tag is already done or replaced. Refresh.', 'status', t.status);
  end if;
  if coalesce(t.apply_state, 'ready') not in ('ready', 'failed') then
    return jsonb_build_object('ok', false, 'error', 'The register is already being updated for this tag. Refresh.', 'apply_state', t.apply_state);
  end if;
  if not price_guard_applies(t.stock_item_id) then
    return jsonb_build_object('ok', false, 'error', 'Custom prices here are for produce only.');
  end if;
  if exists (select 1 from price_apply_op o where o.task_id = t.id and o.proposal_id = t.proposal_id
               and o.state in ('applying', 'applied', 'ambiguous')) then
    return jsonb_build_object('ok', false, 'error', 'Part of this tag is already in the register. Refresh.');
  end if;

  v_price := round(p_price, 2);
  if v_price is null or v_price <= 0 or v_price >= 10000 then return jsonb_build_object('ok', false, 'error', 'Enter a price above 0.'); end if;
  if v_price = round((t.info->>'new')::numeric, 2) then
    return jsonb_build_object('ok', true, 'status', 'unchanged', 'price', v_price, 'task', t.id);
  end if;

  select * into q from retail_price_proposal where id = t.proposal_id;
  if not found then return jsonb_build_object('ok', false, 'error', 'This tag has no price record. Refresh.'); end if;
  v_old := coalesce((t.info->>'old')::numeric, q.old_price);
  v_src := format('owner:custom:%s:%s', t.id, (extract(epoch from clock_timestamp()) * 1000)::bigint);

  res := price_propose(jsonb_build_object('mode', 'authorised', 'item', t.stock_item_id, 'variation', t.square_variation_id,
           'old', v_old, 'new', v_price, 'lane', 'approve', 'method', 'owner',
           'price_pct', case when v_old > 0 then round((v_price - v_old) / v_old * 100, 2) end,
           'old_cost', q.old_cost, 'new_cost', q.new_cost, 'cost_pct', q.cost_pct,
           'source', v_src, 'task_source', t.source_id, 'basis_date', q.basis_date, 'basis_seq', q.basis_seq,
           'supplier', t.supplier, 'invoice_number', t.invoice_number, 'invoice_date', t.invoice_date, 'department', t.department,
           'authorised_by', p_by,
           'label', (t.info - 'old' - 'new' - 'pct' - 'set_by') || jsonb_build_object(
              'pct', case when v_old > 0 then round((v_price - v_old) / v_old * 100, 2) end,
              'set_by', p_by, 'custom', true, 'worked_out', (t.info->>'new')::numeric)));
  if res->>'outcome' <> 'authorised' then
    return jsonb_build_object('ok', false, 'error', 'A newer delivery has changed this price. Refresh and check again.', 'outcome', res->>'outcome');
  end if;
  return jsonb_build_object('ok', true, 'status', 'custom', 'price', v_price, 'task', res->'task', 'proposal', res->'proposal',
                            'register', 'on tag confirm');
end $function$;

revoke all on function public.delivery_tag_custom_price(bigint, numeric, text) from public, anon, authenticated;
grant execute on function public.delivery_tag_custom_price(bigint, numeric, text) to service_role;
