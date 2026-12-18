-- Rollback for 20270114_pin_search_path_aged_jobs.sql (not recommended).
alter function public.delivery_job_age_days(timestamptz, timestamptz) reset search_path;
alter function public.delivery_aged_jobs(integer, timestamptz) reset search_path;
