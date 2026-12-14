-- Guided shifts, server half (14 Dec 2026, Claude; review of Codex PR 75 @ 5303fc4). STAGED: not applied.
-- Release needs Josh's yes and goes SQL -> Edge (delivery-app v42) -> page (PR 75 calls the new routes).
-- Nothing here orders, emails a supplier or changes Square, stock, prices or invoices.
--
-- 1. Ask Josh (H1). PR 75 saves a question as an 'unfinished' note whose text starts "Ask Josh: ". Today any staff name
--    can tick it Done, which closes Josh's question before he has seen it. shift_note_done now refuses that for staff
--    (403 owner_only); Josh (owner key) still closes it. The person who asked can still Remove it (unchanged rule).
--    Nothing else about Done changes.
-- 2. Markdown check on the use-by note itself (H3). PR 75 adds a separate heads-up note per check, so two iPads checking
--    the same yoghurt give two notes, each on Today for 3 days. New table shift_note_checks keeps one check per note per
--    Melbourne day (unique), new shift_note_check() is idempotent (a second device gets already_checked + who), and
--    shift_note_json gains 'checked_today' {by, at, text} (null when none). Only open Use soon notes can be checked.
-- 3. Product history in one call (H4). PR 75 reads up to 65 invoices, four per tap. delivery_product_history() returns,
--    for one stock item, booked invoice lines (last 90 days, newest first, max 30) and shelf-tag changes (last 90 days,
--    max 20). Costs only when p_owner. Shelf prices are what customers see, so tag rows are for everyone.
-- 4. Old staff jobs go to Josh (Josh, 14 Dec: "go ahead"). Staff jobs (shelf tags, counts) still open 2 Melbourne days
--    after they were created show as carried over on the shop iPad (page, from age_days on each job); from 4 days they
--    also go to Josh's inbox. delivery_aged_jobs(p_days, p_now) lists open tag/count jobs at least p_days old, oldest
--    first, max 50, with no costs. Price holds are Josh's decisions, never staff jobs, so they are not listed.
-- 5. (Codex review of #76) Removing a question: the asker can take it back within 15 minutes (a mistake); after that
--    only Josh removes it, the same as Done. Other notes keep today's rule (the creator or Josh).
-- 6. Job age for the shop iPad: delivery_open_job_ages() gives {task id: age_days} for open tag/count jobs, so the Edge
--    can add age_days to each job on /deliveries (and so /today) without replacing delivery_tasks_list.
-- 7. Staff counts leave out Josh's decisions. The Recent deliveries list (delivery_recent_list) and one invoice's lines
--    (delivery_invoice_lines) counted every open job, holds included, as "open jobs". They now count open shelf-tag and
--    count jobs only. That one predicate is the only change, made on the live body (guarded on md5, backed up, and the
--    resulting body checked against an expected md5) rather than copying the whole function here.
-- Replaced functions are guarded on the md5 of the live body this was written against and backed up first.

do $guard$ begin
  if to_regclass('public.shift_note_checks') is not null then
    raise exception 'guided_shifts_server refused: already applied';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.shift_note_done(bigint,text,boolean,timestamp with time zone)'))
     is distinct from '5ea250a7e6c8bbffa53c56d9bf2475c9' then
    raise exception 'guided_shifts_server refused: shift_note_done is not the version this was written against';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.shift_note_json(shift_notes,date)'))
     is distinct from 'bd2fc6f486873a05989178212009831d' then
    raise exception 'guided_shifts_server refused: shift_note_json is not the version this was written against';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.shift_note_remove(bigint,text,boolean,timestamp with time zone)'))
     is distinct from 'c6dfa387b8481d14416e8b9a54a05270' then
    raise exception 'guided_shifts_server refused: shift_note_remove is not the version this was written against';
  end if;
end $guard$;

insert into function_backup (label, fn_name, signature, definition)
select 'pre-guided-shifts-server-2026-12-14', p.proname, pg_get_function_identity_arguments(p.oid), pg_get_functiondef(p.oid)
  from pg_proc p
 where p.oid in ('public.shift_note_done(bigint,text,boolean,timestamp with time zone)'::regprocedure,
                 'public.shift_note_json(shift_notes,date)'::regprocedure,
                 'public.shift_note_remove(bigint,text,boolean,timestamp with time zone)'::regprocedure)
   and not exists (select 1 from function_backup b where b.label = 'pre-guided-shifts-server-2026-12-14' and b.fn_name = p.proname);

-- An Ask Josh question: the page's own marker (PR 75). One place, so a later explicit flag only changes this.
create or replace function public.shift_note_is_question(n shift_notes) returns boolean
language sql immutable set search_path = public as $$
  select n.kind = 'unfinished' and coalesce(n.body, '') like 'Ask Josh: %'
$$;

-- 1. Done: staff can't close a question for Josh.
create or replace function public.shift_note_done(p_id bigint, p_by text, p_owner boolean default false, p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path = public as $function$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_today date := shift_note_day(p_now);
  n shift_notes;
begin
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  select * into n from shift_notes where id = p_id for update;
  if not found then return shift_note_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Note not found.')); end if;
  if n.removed_at is not null then   -- 20261216
    return shift_note_reply(409, jsonb_build_object('ok', false, 'code', 'removed', 'error', 'This note was removed by ' || n.removed_by || '.'));
  end if;
  if n.done_at is not null then
    return shift_note_reply(200, jsonb_build_object('ok', true, 'already_done', true, 'note', shift_note_json(n, v_today)));
  end if;
  if not p_owner and shift_note_is_question(n) then   -- 20261223
    return shift_note_reply(403, jsonb_build_object('ok', false, 'code', 'owner_only',
      'error', 'Only Josh can close a question. Leave it open for him.'));
  end if;
  update shift_notes set done_by = v_by, done_at = p_now, pinned = false where id = p_id returning * into n;
  return shift_note_reply(200, jsonb_build_object('ok', true, 'note', shift_note_json(n, v_today)));
end $function$;

-- 2. One markdown/date check per note per Melbourne day.
create table public.shift_note_checks (
  id bigint generated always as identity primary key,
  note_id bigint not null references public.shift_notes(id),
  day date not null,
  checked_by text not null,
  body text not null default '' check (char_length(body) <= 200),
  op_id uuid not null unique,
  created_at timestamptz not null default now(),
  unique (note_id, day)
);
alter table public.shift_note_checks enable row level security;
revoke all on public.shift_note_checks from anon, authenticated;

create or replace function public.shift_note_check(p_id bigint, p_by text, p_body text, p_op uuid,
                                                   p_owner boolean default false, p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path = public as $function$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_body text := left(btrim(coalesce(p_body, '')), 200);
  v_today date := shift_note_day(p_now);
  n shift_notes;
  c shift_note_checks;
begin
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  if p_op is null then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Missing request id.'));
  end if;
  select * into c from shift_note_checks where op_id = p_op;   -- a retry of the same tap
  if found then
    select * into n from shift_notes where id = c.note_id;
    return shift_note_reply(200, jsonb_build_object('ok', true, 'replayed', true, 'note', shift_note_json(n, v_today)));
  end if;
  select * into n from shift_notes where id = p_id for update;
  if not found then return shift_note_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Note not found.')); end if;
  if n.kind <> 'use_soon' or n.done_at is not null or n.removed_at is not null then
    return shift_note_reply(409, jsonb_build_object('ok', false, 'code', 'closed', 'error', 'This note is no longer open.'));
  end if;
  select * into c from shift_note_checks where note_id = p_id and day = v_today;
  if found then   -- another iPad got there first today
    return shift_note_reply(200, jsonb_build_object('ok', true, 'already_checked', true, 'note', shift_note_json(n, v_today)));
  end if;
  insert into shift_note_checks (note_id, day, checked_by, body, op_id, created_at)
  values (p_id, v_today, v_by, v_body, p_op, p_now);
  return shift_note_reply(200, jsonb_build_object('ok', true, 'note', shift_note_json(n, v_today)));
end $function$;
revoke all on function public.shift_note_check(bigint, text, text, uuid, boolean, timestamptz) from public, anon, authenticated;
grant execute on function public.shift_note_check(bigint, text, text, uuid, boolean, timestamptz) to service_role;

-- shift_note_json: the same object plus 'checked_today'.
create or replace function public.shift_note_json(n shift_notes, p_today date)
returns jsonb language sql stable security definer set search_path = public as $function$
  select jsonb_build_object('id', n.id, 'kind', n.kind, 'department', n.department, 'body', n.body, 'use_by', n.use_by,
           'stock_item_id', n.stock_item_id,
           'item', coalesce((select s.name from stock_items s where s.id = n.stock_item_id), n.item_text),
           'qty', n.qty, 'photo_path', n.photo_path, 'created_by', n.created_by, 'created_at', n.created_at,
           'pinned', n.pinned, 'done_by', n.done_by, 'done_at', n.done_at,
           'removed_by', n.removed_by, 'removed_at', n.removed_at,
           'urgent', n.kind = 'use_soon' and n.done_at is null and n.removed_at is null and n.use_by <= p_today,
           'hide_from', shift_note_hide_from(n),
           'state', case when n.removed_at is not null then 'removed'
                         when n.done_at is not null then case when shift_note_day(n.done_at) = p_today then 'done_today' else 'done' end
                         when shift_note_hide_from(n) <= p_today then 'expired' else 'open' end,
           'checked_today', (select jsonb_build_object('by', c.checked_by, 'at', c.created_at, 'text', c.body)
                               from shift_note_checks c where c.note_id = n.id and c.day = p_today))
$function$;

-- 3. Product history for one stock item.
create or replace function public.delivery_product_history(p_stock_item_id bigint, p_owner boolean default false,
                                                            p_now timestamptz default now())
returns jsonb language sql stable security definer set search_path = public, pg_temp as $function$
  with s as (select id, name, department from stock_items where id = p_stock_item_id),
  since as (select (shift_note_day(p_now) - 90) d),
  lines as (
    select l.source_id, l.supplier, l.invoice_number, l.invoice_date, l.description, l.qty, l.unit,
           l.unit_price_ex_gst, l.line_total_ex_gst
      from invoice_lines l, since
     where l.stock_item_id = p_stock_item_id and l.booked and l.invoice_date >= since.d
     order by l.invoice_date desc, l.id desc limit 30),
  tags as (
    select t.created_at, t.status, t.info->>'old' old_price, t.info->>'new' new_price, t.info->>'per' per, t.done_by, t.done_at
      from delivery_tasks t, since
     where t.kind = 'tag' and t.stock_item_id = p_stock_item_id and t.created_at >= since.d
     order by t.created_at desc limit 20)
  select case when not exists (select 1 from s) then null else jsonb_build_object(
    'stock_item_id', (select id from s), 'name', (select name from s), 'department', (select department from s),
    'since', (select d from since), 'owner', p_owner,
    'deliveries', coalesce((select jsonb_agg(jsonb_build_object(
        'source_id', source_id, 'supplier', supplier, 'invoice_number', invoice_number, 'invoice_date', invoice_date,
        'description', description, 'qty', qty, 'unit', unit)
        || case when p_owner then jsonb_build_object('unit_price_ex_gst', unit_price_ex_gst, 'line_total_ex_gst', line_total_ex_gst)
                else '{}'::jsonb end
        order by invoice_date desc) from lines), '[]'::jsonb),
    'shelf_changes', coalesce((select jsonb_agg(jsonb_build_object('at', created_at, 'old', old_price, 'new', new_price,
        'per', per, 'status', status, 'done_by', done_by, 'done_at', done_at) order by created_at desc) from tags), '[]'::jsonb),
    'open_jobs', (select count(*) from delivery_tasks t where t.stock_item_id = p_stock_item_id and t.status = 'open'
                    and t.kind in ('tag', 'count')))
  end
$function$;
revoke all on function public.delivery_product_history(bigint, boolean, timestamptz) from public, anon, authenticated;
grant execute on function public.delivery_product_history(bigint, boolean, timestamptz) to service_role;
revoke all on function public.shift_note_is_question(shift_notes) from public, anon, authenticated;
grant execute on function public.shift_note_is_question(shift_notes) to service_role;

create or replace function public.delivery_job_age_days(p_created timestamptz, p_now timestamptz default now())
 returns integer language sql immutable
as $function$
  select ((p_now at time zone 'Australia/Melbourne')::date - (p_created at time zone 'Australia/Melbourne')::date)::int
$function$;

create or replace function public.delivery_aged_jobs(p_days integer default 4, p_now timestamptz default now())
 returns jsonb language sql stable
as $function$
  with j as (
    select t.id, t.kind, t.supplier, t.invoice_number, t.invoice_date, t.source_id, t.stock_item_id,
           coalesce(t.info->>'name', t.info->>'description') as name, t.info->>'old' as old_price,
           t.info->>'new' as new_price, t.info->>'per' as per, public.delivery_job_age_days(t.created_at, p_now) as age_days
      from delivery_tasks t
     where t.status = 'open' and t.kind in ('tag', 'count')
       and public.delivery_job_age_days(t.created_at, p_now) >= greatest(coalesce(p_days, 4), 0))
  select jsonb_build_object('days', greatest(coalesce(p_days, 4), 0), 'total', (select count(*) from j),
    'jobs', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'supplier', supplier,
        'invoice_number', invoice_number, 'invoice_date', invoice_date, 'source_id', source_id,
        'stock_item_id', stock_item_id, 'name', name, 'old', old_price, 'new', new_price, 'per', per,
        'age_days', age_days) order by age_days desc, id)
      from (select * from j order by age_days desc, id limit 50) x), '[]'::jsonb))
$function$;
revoke all on function public.delivery_job_age_days(timestamptz, timestamptz) from public, anon, authenticated;
grant execute on function public.delivery_job_age_days(timestamptz, timestamptz) to service_role;
revoke all on function public.delivery_aged_jobs(integer, timestamptz) from public, anon, authenticated;
grant execute on function public.delivery_aged_jobs(integer, timestamptz) to service_role;

-- 5. Remove: a question stays for Josh. The asker may take it back within 15 minutes; then only Josh removes it.
create or replace function public.shift_note_remove(p_id bigint, p_by text, p_owner boolean default false, p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path = public as $function$
declare
  v_by text := left(btrim(coalesce(p_by, '')), 40);
  v_today date := shift_note_day(p_now);
  n shift_notes;
begin
  if not (order_staff_ok(v_by) or (p_owner and v_by = 'Josh')) then
    return shift_note_reply(400, jsonb_build_object('ok', false, 'code', 'invalid', 'error', 'Pick your name first.'));
  end if;
  select * into n from shift_notes where id = p_id for update;
  if not found then return shift_note_reply(404, jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Note not found.')); end if;
  if n.removed_at is not null then
    return shift_note_reply(200, jsonb_build_object('ok', true, 'already_removed', true, 'removed_by', n.removed_by));
  end if;
  if not p_owner and v_by <> n.created_by then
    return shift_note_reply(403, jsonb_build_object('ok', false, 'code', 'not_yours',
      'error', 'Only ' || n.created_by || ' or Josh can remove this.'));
  end if;
  if not p_owner and shift_note_is_question(n) and p_now > n.created_at + interval '15 minutes' then
    return shift_note_reply(403, jsonb_build_object('ok', false, 'code', 'owner_only',
      'error', 'Josh may already be looking at this question. Leave it for him to close.'));
  end if;
  update shift_notes set removed_by = v_by, removed_at = p_now, pinned = false where id = p_id returning * into n;
  return shift_note_reply(200, jsonb_build_object('ok', true, 'removed_by', v_by, 'note', shift_note_json(n, v_today)));
end $function$;

-- 6. Age of each open staff job, for the shop iPad's "carried over" mark.
create or replace function public.delivery_open_job_ages(p_now timestamptz default now())
 returns jsonb language sql stable set search_path = public
as $function$
  select coalesce(jsonb_object_agg(t.id::text, public.delivery_job_age_days(t.created_at, p_now)), '{}'::jsonb)
    from delivery_tasks t where t.status = 'open' and t.kind in ('tag', 'count')
$function$;
revoke all on function public.delivery_open_job_ages(timestamptz) from public, anon, authenticated;
grant execute on function public.delivery_open_job_ages(timestamptz) to service_role;

-- 7. Open-job counts: shelf tags and counts only (holds/noprice are Josh's, never staff jobs).
do $counts$
declare
  r record; v text; n int;
  want_old constant jsonb := '{"delivery_invoice_lines":"dd83448ea4841753219276d4fe232cd5","delivery_recent_list":"13b71fe2cdab7aa9ece7d53a368e5cd0"}';
  want_new constant jsonb := '{"delivery_invoice_lines":"ec4ebaf3cca25deffb3914bb9ee14ef6","delivery_recent_list":"59dd95c7a1729629475dd89111cbcbca"}';
  pat constant text := 't.status = ''open'')';
  rep constant text := 't.status = ''open'' and t.kind in (''tag'', ''count''))';
begin
  for r in select p.oid, p.proname, p.prosrc from pg_proc p
            where p.oid in ('public.delivery_invoice_lines(text,boolean)'::regprocedure, 'public.delivery_recent_list(text)'::regprocedure) loop
    if md5(r.prosrc) is distinct from want_old->>r.proname then
      raise exception 'guided_shifts_server refused: % is not the version this was written against', r.proname;
    end if;
    insert into function_backup (label, fn_name, signature, definition)
      select 'pre-guided-shifts-server-2026-12-14', r.proname, pg_get_function_identity_arguments(r.oid), pg_get_functiondef(r.oid)
       where not exists (select 1 from function_backup b where b.label = 'pre-guided-shifts-server-2026-12-14' and b.fn_name = r.proname);
    v := pg_get_functiondef(r.oid);
    n := (length(v) - length(replace(v, pat, ''))) / length(pat);
    if n <> 1 then raise exception 'guided_shifts_server refused: % has % open-job counts, expected 1', r.proname, n; end if;
    execute replace(v, pat, rep);
    if (select md5(prosrc) from pg_proc where oid = r.oid) is distinct from want_new->>r.proname then
      raise exception 'guided_shifts_server refused: % did not come out as expected', r.proname;
    end if;
  end loop;
end $counts$;
