CREATE OR REPLACE FUNCTION public.news_ev_tick()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare snk text := (select value from runner_settings where key='stocknews_api_key');
 ek text := (select value from runner_settings where key='eodhd_api_key'); n int;
begin
 update news_ev v set sn_status=r.status_code, sn_body=case when r.status_code=200 and r.content ~ '^\s*\{' then r.content::jsonb end
  from net._http_response r where r.id=v.sn_req and v.sn_status is null;
 update news_ev v set eod_status=r.status_code, eod_body=case when r.status_code=200 and r.content ~ '^\s*\[' then r.content::jsonb end
  from net._http_response r where r.id=v.eod_req and v.eod_status is null;
 update news_ev set sn_req=null, sn_status=null, tries=tries+1 where (sn_status=429 or sn_status>=500) and tries<5;
 update news_ev set eod_req=null, eod_status=null, tries=tries+1 where (eod_status=429 or eod_status>=500) and tries<5;
 update news_ev v set sn_req = net.http_get('https://stocknewsapi.com/api/v1?tickers='||v.tk||'&date='||to_char(v.date-3,'MMDDYYYY')||'-'||to_char(v.date,'MMDDYYYY')||'&items=50&page=1&token='||snk)
  where (v.symbol_id,v.date) in (select symbol_id,date from news_ev where sn_req is null order by date limit 2);
 update news_ev v set eod_req = net.http_get('https://eodhd.com/api/news?s='||v.tk||'.US&from='||to_char(v.date-3,'YYYY-MM-DD')||'&to='||to_char(v.date,'YYYY-MM-DD')||'&limit=50&fmt=json&api_token='||ek)
  where (v.symbol_id,v.date) in (select symbol_id,date from news_ev where eod_req is null order by date limit 2);
 get diagnostics n = row_count;
 insert into runner_settings(key,value) values ('eodhd_calls:'||to_char(now() at time zone 'utc','YYYY-MM-DD'), (n*5)::text)
  on conflict (key) do update set value=(runner_settings.value::int + n*5)::text;
 if not exists (select 1 from news_ev where sn_status is null or eod_status is null) then
  update runner_settings set value='1' where key='news_ev_done';
  perform cron.unschedule('news-ev');
 end if;
end $function$;
