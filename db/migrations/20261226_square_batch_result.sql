-- A failed HTTP request need not include a Square errors array. Preserve
-- evidence of every failed batch so a partial push cannot mark a poll good.
create function square_count_guard.batch_errors(reply jsonb, batch_no bigint)
returns jsonb language sql immutable set search_path=pg_catalog,pg_temp as $check$
 select case
   when jsonb_typeof(reply#>'{body,errors}')='array'
     and reply#>'{body,errors}' <> '[]'::jsonb then reply#>'{body,errors}'
   when reply->>'status'='200' and jsonb_typeof(reply->'body')='object'
     and coalesce(reply#>'{body,errors}','[]'::jsonb)='[]'::jsonb then '[]'::jsonb
   else jsonb_build_array(jsonb_build_object('code','INVENTORY_BATCH_FAILED',
       'batch',batch_no,'status',reply->>'status'))
 end
$check$;
revoke all on function square_count_guard.batch_errors(jsonb,bigint) from public,anon,authenticated,service_role;
do $patch$
declare
 writer text:=pg_get_functiondef('public.push_inventory_to_square()'::regprocedure);
 original text:=$old$    v_status := (v_resp->>'status')::int;
    if v_status = 200 then v_total := v_total + rec.n;
    else v_errors := v_errors || coalesce(v_resp->'body'->'errors','[]'::jsonb); end if;$old$;
 revised text:=$new$    if square_count_guard.batch_errors(v_resp,rec.grp) = '[]'::jsonb then
      v_total := v_total + rec.n;
    else
      v_errors := v_errors || square_count_guard.batch_errors(v_resp,rec.grp);
    end if;$new$;
 bad jsonb;
begin
 if position(original in writer)=0 or position('square_count_guard.pull()' in writer)=0 then
   raise exception 'Unexpected inventory writer signature';
 end if;
 foreach bad in array array[null::jsonb,'{}','{"status":503,"body":{}}','{"status":429,"body":{"errors":[]}}',
    '{"status":200,"body":{"errors":[{"code":"FAILED"}]}}','{"status":200,"body":null}'] loop
   if not (jsonb_array_length(square_count_guard.batch_errors(bad,0))>0) then raise exception 'Failure masked'; end if;
 end loop;
 if square_count_guard.batch_errors('{"status":200,"body":{}}',0) is distinct from '[]'::jsonb
    or square_count_guard.batch_errors('{"status":200,"body":{"counts":[],"errors":[]}}',1) is distinct from '[]'::jsonb then
   raise exception 'Valid reply rejected';
 end if;
 execute replace(writer,original,revised);
end $patch$;
