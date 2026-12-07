CREATE OR REPLACE FUNCTION public.mc_avbs_tick()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
declare r record; k text;
begin
  select value into k from runner_settings where key='av_key';
  select * into r from mc_avbs where req is null order by symbol_id limit 1 for update skip locked;
  if not found then perform cron.unschedule('mc-avbs'); return; end if;
  update mc_avbs set req = net.http_get(format('https://www.alphavantage.co/query?function=BALANCE_SHEET&symbol=%s&apikey=%s', r.code, k), timeout_milliseconds := 60000) where symbol_id=r.symbol_id;
end $function$;
