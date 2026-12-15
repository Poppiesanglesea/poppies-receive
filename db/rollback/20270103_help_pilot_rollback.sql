-- Run only after reverting the pilot Edge and page.
drop function if exists public.help_access(uuid,text);
drop table if exists public.help_pilot;
