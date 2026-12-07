CREATE OR REPLACE FUNCTION public.rank_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; k int;
begin
  select year into r from rank_q where not done order by year limit 1 for update skip locked;
  if r.year is null then perform cron.unschedule(jobname) from cron.job where jobname like 'rank-q%'; return 0; end if;
  begin k := rank_ms2(r.year); update rank_q set done=true, n=k where year=r.year;
  exception when others then update rank_q set done=true, err=left(sqlerrm,200) where year=r.year; end;
  return 1;
end $function$;
