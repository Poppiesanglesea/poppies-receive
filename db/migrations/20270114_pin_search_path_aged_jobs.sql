-- pin_search_path_delivery_aged_jobs — fix the 2 "function search path mutable" security warnings. 18 Dec 2026.
-- Josh, 18 Dec: "go ahead and repair".
-- Behaviour unchanged: both functions only use public tables and built-ins. Checked after: age of a 5-day-old
--   job = 5, delivery_aged_jobs(4) still returns its 3 jobs.
-- Applied live 18 Dec 2026 ~6:06 pm Melbourne as migration pin_search_path_delivery_aged_jobs. This file is the repo record.
-- Note: any later CREATE OR REPLACE of these functions must keep the SET search_path line, or the warning returns.

alter function public.delivery_job_age_days(timestamptz, timestamptz) set search_path = pg_catalog, pg_temp;
alter function public.delivery_aged_jobs(integer, timestamptz) set search_path = public, pg_catalog, pg_temp;
