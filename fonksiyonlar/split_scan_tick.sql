CREATE OR REPLACE FUNCTION public.split_scan_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; n int:=0; t0 timestamptz := clock_timestamp();
begin
  for r in select symbol_id from split_scan_q where not done limit 500 for update skip locked loop
    exit when clock_timestamp()-t0 > interval '75 seconds';
    perform split_scan(r.symbol_id); update split_scan_q set done=true where symbol_id=r.symbol_id; n:=n+1;
  end loop;
  if n=0 then perform cron.unschedule(jobname) from cron.job where jobname like 'ss-q%'; end if;
  return n;
end $function$;
