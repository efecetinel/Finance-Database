CREATE OR REPLACE FUNCTION public.av_tr_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; k text := (select value from runner_settings where key='alphavantage_api_key'); c int := 0;
begin
  update av_tr a set body=case when x.content ~ '^\s*[\{\[]' then x.content::jsonb else to_jsonb(x.content) end from net._http_response x where x.id=a.rid and a.body is null;
  -- hız sınırına takılanları yeniden sıraya al
  update av_tr set rid=null, body=null where body ? 'Information' and body->>'Information' ilike '%request%';
  for r in select * from av_tr where rid is null order by symbol, quarter limit 4 loop
    update av_tr set sent_at=now(), rid=net.http_get('https://www.alphavantage.co/query?function='||case when r.quarter='EARNINGS' then 'EARNINGS&symbol='||r.symbol else 'EARNINGS_CALL_TRANSCRIPT&symbol='||r.symbol||'&quarter='||r.quarter end||'&apikey='||k) where symbol=r.symbol and quarter=r.quarter;
    c := c+1;
  end loop;
  if c=0 and not exists (select 1 from av_tr where body is null) then perform cron.unschedule('av_tr_tick'); end if;
  return c; end $function$;
