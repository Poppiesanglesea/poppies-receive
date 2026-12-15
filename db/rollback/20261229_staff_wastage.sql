-- Retain the audit log.
drop function if exists public.staff_waste_log(jsonb),public.staff_waste_list(boolean),public.staff_waste_review(uuid,text);
