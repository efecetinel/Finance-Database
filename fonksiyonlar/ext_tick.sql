CREATE OR REPLACE FUNCTION public.ext_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record; k int;
begin
  select year into r from ext_q where not done order by year limit 1 for update skip locked;
  if r.year is null then perform cron.unschedule(jobname) from cron.job where jobname like 'ext-q%'; return 0; end if;
  begin k := ext_scan(r.year); update ext_q set done=true, n=k where year=r.year;
  exception when others then update ext_q set done=true, err=left(sqlerrm,200) where year=r.year; end;
  return 1;
end $function$;
