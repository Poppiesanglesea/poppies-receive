-- 17 Dec 2026 (Josh): his own price for a half/quarter shelf tag, from his phone (owner key only).
-- A half/quarter price normally follows the whole (55% / 30%, rounded up to 5c). This lets Josh replace the worked-out
-- price of ONE half/quarter on an open shelf-tag job, before that tag's price has reached the register.
--   * Only a 'part' operation in state ready or failed, on an open apply_on_confirm Produce tag job that is not being
--     applied right now. Never one that is applying/applied/ambiguous (it may already be in Square), blocked/conflict
--     (Josh first settles what the register shows), skipped or superseded.
--   * Refused above the whole's new price (almost always a typo).
--   * The operation's idempotency generation goes up, so the next Square write always uses a fresh key.
--   * The register still changes only when staff confirm the tag (a new custom price on the WHOLE re-derives every
--     half/quarter again from 55%/30%, replacing this).
--   * delivery_tasks_list: each half/quarter row also carries custom + worked_out so the page can say "Josh's price".
-- Rollback: db/rollback/20270110_half_tag_custom_price_rollback.sql
create or replace function public.delivery_tag_part_custom_price(p_op_id bigint, p_price numeric, p_by text default 'Josh')
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions', 'pg_temp'
as $function$
declare
  v_item bigint; o price_apply_op%rowtype; t delivery_tasks%rowtype; v_main int; v_cents int; v_by text := left(btrim(coalesce(p_by, 'Josh')), 40);
begin
  select stock_item_id into v_item from price_apply_op where id = p_op_id;
  if not found then return jsonb_build_object('ok', false, 'error', 'That tag wasn''t found. Refresh.'); end if;
  perform price_item_lock(v_item);
  select * into o from price_apply_op where id = p_op_id for update;
  select * into t from delivery_tasks where id = o.task_id for update;
  if o.role <> 'part' then return jsonb_build_object('ok', false, 'error', 'Use Custom price on the whole tag for this one.'); end if;
  if t.id is null or t.kind <> 'tag' or t.status <> 'open' or t.price_mode is distinct from 'apply_on_confirm'
     or o.proposal_id is distinct from t.proposal_id then
    return jsonb_build_object('ok', false, 'error', 'This tag is already done or replaced. Refresh.');
  end if;
  if coalesce(t.apply_state, 'ready') not in ('ready', 'failed', 'partial', 'conflict') then
    return jsonb_build_object('ok', false, 'error', 'The register is being updated for this tag. Refresh.', 'apply_state', t.apply_state);
  end if;
  if not price_guard_applies(t.stock_item_id) then
    return jsonb_build_object('ok', false, 'error', 'Custom prices here are for produce only.');
  end if;
  if o.state in ('applying', 'applied', 'ambiguous') then
    return jsonb_build_object('ok', false, 'error', 'This tag''s price is already in the register. Refresh.');
  end if;
  if o.state in ('blocked', 'conflict') then
    return jsonb_build_object('ok', false, 'error', 'Check what the register shows for this tag first (Prices to check).');
  end if;
  if o.state not in ('ready', 'failed') then
    return jsonb_build_object('ok', false, 'error', 'This tag is already done or replaced. Refresh.');
  end if;

  v_cents := round(p_price * 100)::int;
  if p_price is null or v_cents <= 0 or v_cents >= 1000000 then return jsonb_build_object('ok', false, 'error', 'Enter a price above 0.'); end if;
  select target_cents into v_main from price_apply_op where task_id = t.id and proposal_id = t.proposal_id and role = 'main';
  if v_main is not null and v_cents > v_main then
    return jsonb_build_object('ok', false, 'error', format('That''s more than the whole price ($%s). Check the number.', to_char(v_main / 100.0, 'FM9990.00')));
  end if;
  if v_cents = o.target_cents then
    return jsonb_build_object('ok', true, 'status', 'unchanged', 'price', round(v_cents / 100.0, 2), 'op', o.id);
  end if;

  update price_apply_op
     set target_cents = v_cents, gen = gen + 1, state = 'ready', claim_token = null, updated_at = now(),
         label = label || jsonb_build_object('custom', true, 'set_by', v_by,
                                             'worked_out', coalesce((label->>'worked_out')::numeric, round(o.target_cents / 100.0, 2))),
         last_result = coalesce(last_result, '{}') || jsonb_build_object('custom_price', v_cents, 'by', v_by)
   where id = o.id;
  update retail_price_proposal q
     set parts = (select coalesce(jsonb_agg(case when e->>'variation' = o.square_variation_id
                                                 then e || jsonb_build_object('to', round(v_cents / 100.0, 2), 'custom', true) else e end), '[]'::jsonb)
                    from jsonb_array_elements(q.parts) e)
   where q.id = o.proposal_id;
  insert into price_apply_audit (task_id, proposal_id, op_id, idem_key, source_id, stock_item_id, square_variation_id, expected_old, new_price, outcome, by)
  values (o.task_id, o.proposal_id, o.id, price_op_key(o.id, o.gen + 1), t.source_id, o.stock_item_id, o.square_variation_id,
          o.expected_cents / 100.0, v_cents / 100.0, 'owner_custom_part', v_by);
  return jsonb_build_object('ok', true, 'status', 'custom', 'price', round(v_cents / 100.0, 2), 'op', o.id, 'task', t.id,
                            'worked_out', coalesce((o.label->>'worked_out')::numeric, round(o.target_cents / 100.0, 2)), 'register', 'on tag confirm');
end $function$;
revoke all on function public.delivery_tag_part_custom_price(bigint, numeric, text) from public, anon, authenticated;
grant execute on function public.delivery_tag_part_custom_price(bigint, numeric, text) to service_role;

-- staff list: each half/quarter row also says whether Josh set its price, and the worked-out price it replaced
do $m$
declare d text; a text;
begin
  d := pg_get_functiondef('public.delivery_tasks_list()'::regprocedure);
  a := $a$'per', o.label->>'per', 'old'$a$;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'delivery_tasks_list changed'; end if;
  execute replace(d, a, $b$'per', o.label->>'per', 'custom', coalesce((o.label->>'custom')::boolean, false), 'worked_out', (o.label->>'worked_out')::numeric, 'old'$b$);
end $m$;
