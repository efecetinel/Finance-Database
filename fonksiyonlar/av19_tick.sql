CREATE OR REPLACE FUNCTION public.av19_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; k text := (select value from runner_settings where key='alphavantage_api_key'); c int := 0;
begin
  update av19 a set body=case when x.content ~ '^\s*[\{\[]' then x.content::jsonb else to_jsonb(x.content) end from net._http_response x where x.id=a.rid and a.body is null;
  update av19 set rid=null, body=null where body ? 'Information' and body->>'Information' ~* 'request|burst|spread';
  for r in select * from av19 where rid is null order by quarter='EARNINGS' desc, symbol_id, quarter limit 4 loop
    update av19 set sent_at=now(), rid=net.http_get('https://www.alphavantage.co/query?function='||case when r.quarter='EARNINGS' then 'EARNINGS&symbol='||r.q_symbol else 'EARNINGS_CALL_TRANSCRIPT&symbol='||r.q_symbol||'&quarter='||r.quarter end||'&apikey='||k) where symbol_id=r.symbol_id and quarter=r.quarter;
    c := c+1;
  end loop;
  if c=0 and not exists (select 1 from av19 where body is null) then perform cron.unschedule('av19_tick'); end if;
  return c; end $function$;
