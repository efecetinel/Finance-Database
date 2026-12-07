CREATE OR REPLACE FUNCTION public.av_probe_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record;
begin
  for r in select permaticker, av_code from av_eps_probe where req is null order by permaticker limit 1 loop
    update av_eps_probe set req=net.http_get('https://www.alphavantage.co/query?function=EARNINGS&symbol='||r.av_code||'&apikey='||(select value from runner_settings where key='av_key'), timeout_milliseconds:=60000) where permaticker=r.permaticker;
  end loop;
  if not exists (select 1 from av_eps_probe where req is null) then perform cron.unschedule('av-probe'); end if;
  return 1;
end $function$;
