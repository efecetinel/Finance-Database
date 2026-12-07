CREATE OR REPLACE FUNCTION public.rv_av_tick()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
declare r record; k text;
begin
  select value into k from runner_settings where key='av_key';
  select * into r from rv_av where req is null order by symbol_id, year limit 1 for update skip locked;
  if not found then perform cron.unschedule('rv-av'); return; end if;
  update rv_av set req = net.http_get(format('https://www.alphavantage.co/query?function=TIME_SERIES_DAILY&symbol=%s&outputsize=full&datatype=csv&apikey=%s', r.code, k), timeout_milliseconds := 60000) where symbol_id=r.symbol_id and year=r.year;
end $function$;
