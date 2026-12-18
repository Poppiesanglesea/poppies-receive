-- Rollback of 20270110_half_tag_custom_price. Prices Josh already set stay on their operations (the register still
-- changes only on tag confirm); only the function and the two extra list fields go.
drop function if exists public.delivery_tag_part_custom_price(bigint, numeric, text);
do $m$
declare d text; a text;
begin
  d := pg_get_functiondef('public.delivery_tasks_list()'::regprocedure);
  a := $a$'per', o.label->>'per', 'custom', coalesce((o.label->>'custom')::boolean, false), 'worked_out', (o.label->>'worked_out')::numeric, 'old'$a$;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'delivery_tasks_list not as 20270110 left it'; end if;
  execute replace(d, a, $b$'per', o.label->>'per', 'old'$b$);
end $m$;
