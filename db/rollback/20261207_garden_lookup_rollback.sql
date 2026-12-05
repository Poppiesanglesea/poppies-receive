-- Rollback of 20261207_garden_lookup (5 Dec 2026). Apply as one transaction.
-- Drops the six functions (and the json helper). Tables with nothing staff or Josh made (sizes, settings, and media /
-- unmatched with no rows) are dropped; media and unmatched holding rows are kept as *_archived so no photo record or
-- report is lost. The bucket is removed only when it holds no files; otherwise it stays (private) and a notice says so.
-- Never touches Square, the Square mirror, or any other table.
do $guard$ begin
  if to_regclass('public.garden_lookup_sizes') is null then
    raise exception 'garden_lookup rollback refused: not applied (garden_lookup_sizes missing)';
  end if;
  if to_regclass('public.garden_lookup_media_archived') is not null or to_regclass('public.garden_lookup_unmatched_archived') is not null then
    raise exception 'garden_lookup rollback refused: an earlier *_archived table exists; rename or drop it first';
  end if;
end $guard$;

drop function public.garden_catalogue();
drop function public.garden_media_add(text, text, text, text, text, text);
drop function public.garden_media_remove(bigint, text);
drop function public.garden_unmatched_add(uuid, text, text, numeric, text, text);
drop function public.garden_unmatched_list();
drop function public.garden_unmatched_done(bigint, text);
drop function public.garden_unmatched_json(public.garden_lookup_unmatched);
drop table public.garden_lookup_sizes;
drop table public.garden_lookup_settings;

do $keep$ begin
  if exists (select 1 from public.garden_lookup_media) then
    alter table public.garden_lookup_media rename to garden_lookup_media_archived;
    raise notice 'garden_lookup_media kept as garden_lookup_media_archived';
  else drop table public.garden_lookup_media; end if;
  if exists (select 1 from public.garden_lookup_unmatched) then
    alter table public.garden_lookup_unmatched rename to garden_lookup_unmatched_archived;
    raise notice 'garden_lookup_unmatched kept as garden_lookup_unmatched_archived';
  else drop table public.garden_lookup_unmatched; end if;
  if exists (select 1 from storage.objects where bucket_id = 'garden-lookup') then
    raise notice 'bucket garden-lookup kept: it holds files (still private)';
  else
    delete from storage.buckets where id = 'garden-lookup';
  end if;
end $keep$;
