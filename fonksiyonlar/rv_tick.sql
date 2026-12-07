CREATE OR REPLACE FUNCTION public.rv_tick()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare y int;
begin
  select year into y from rv_q where not done order by year limit 1 for update skip locked;
  if not found then perform cron.unschedule('rv-scan'); return; end if;
  begin perform rv_scan(y); update rv_q set done=true, err=null where year=y;
  exception when others then update rv_q set done=true, err=sqlerrm where year=y; end;
end $function$;
