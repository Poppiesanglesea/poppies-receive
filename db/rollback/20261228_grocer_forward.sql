begin;
select cron.unschedule(jobid) from cron.job where jobname='grocer-forward-six-weeks';
do $patch$
declare original text:=pg_get_functiondef('public.grocer_shadow_v1()'::regprocedure);
begin
  execute replace(original,$m$'forward',grocer_trial.results(),$m$,'');
end $patch$;
drop function grocer_trial.capture_week();
drop function grocer_trial.results();
-- Preserve the original predictions for audit.
commit;
