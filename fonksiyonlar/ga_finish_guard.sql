CREATE OR REPLACE FUNCTION public.ga_finish_guard()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 if exists (select 1 from ga_q where not done) then return; end if;
 perform cron.unschedule('ga_finish_guard');
 perform ga_finish();
end $function$;
