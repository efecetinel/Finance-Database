CREATE OR REPLACE FUNCTION public.av_news_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; k text := (select value from runner_settings where key='alphavantage_api_key'); c int := 0;
begin
  for r in select * from av_news where rid is null order by event_id limit 4 loop
    update av_news set sent_at=now(), rid=net.http_get('https://www.alphavantage.co/query?function=NEWS_SENTIMENT&tickers='||replace(r.code,'.','-')||'&time_from='||to_char(r.date-1,'YYYYMMDD')||'T0000&time_to='||to_char(r.date,'YYYYMMDD')||'T2359&limit=200&apikey='||k) where event_id=r.event_id;
    c := c+1;
  end loop;
  update av_news a set body=case when x.content ~ '^\s*[\{\[]' then x.content::jsonb else to_jsonb(x.content) end from net._http_response x where x.id=a.rid and a.body is null;
  if c=0 and not exists (select 1 from av_news where body is null) then perform cron.unschedule('av_news_tick'); end if;
  return c; end $function$;
