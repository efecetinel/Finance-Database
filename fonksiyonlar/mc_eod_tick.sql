CREATE OR REPLACE FUNCTION public.mc_eod_tick()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
declare r record; k text;
begin
  select value into k from runner_settings where key='eodhd_api_key';
  for r in select * from mc_eodq where req is null order by symbol_id, year limit 5 for update skip locked loop
    update mc_eodq set req = net.http_get(format('https://eodhd.com/api/historical-market-cap/%s.US?api_token=%s&from=%s&to=%s&fmt=json', r.code, k, r.d0 - 10, coalesce(r.d1, r.d0) + 10), timeout_milliseconds := 60000)
      where symbol_id=r.symbol_id and year=r.year;
  end loop;
  if not exists (select 1 from mc_eodq where req is null) then perform cron.unschedule('mc-eod'); end if;
end $function$;
