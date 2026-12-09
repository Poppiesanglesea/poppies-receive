-- Rollback of 20261217_customer_enquiries. Refuses while any enquiry exists (customer details are never thrown away by
-- accident). Running low requests the enquiries added stay on Running low.
do $r$ begin
  if to_regclass('public.customer_enquiries') is null then raise exception 'rollback refused: customer_enquiries not applied'; end if;
  if exists (select 1 from public.customer_enquiries) then raise exception 'rollback refused: customer_enquiries has rows'; end if;
end $r$;
drop function public.customer_enquiry_remove(bigint, text, boolean, timestamptz);
drop function public.customer_enquiry_set_status(bigint, text, text, boolean, timestamptz);
drop function public.customer_enquiry_add(uuid, jsonb, text, boolean, timestamptz);
drop function public.customer_enquiries_list(timestamptz);
drop function public.customer_enquiry_clear_phones(timestamptz);
drop function public.customer_enquiry_json(public.customer_enquiries);
drop function public.customer_enquiry_reply(integer, jsonb);
drop table public.customer_enquiries;
