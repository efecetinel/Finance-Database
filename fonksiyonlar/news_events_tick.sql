CREATE OR REPLACE FUNCTION public.news_events_tick(p_n integer DEFAULT 4)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- news_events kuyruğu: yanıtı gelenleri ayrıştırır, 503/hata alanları yeniden kuyruğa koyar, p_n yeni istek gönderir (Stock News API hız sınırı).
declare k text; r record; c int := 0;
begin
  update news_events e set status = h.status_code,
    items = case when h.status_code=200 then coalesce((h.content::jsonb)->'data','[]'::jsonb) end
  from net._http_response h where h.id=e.rid and e.status is null;
  update news_events set rid=null, status=null, sent_at=null where status is not null and status<>200;
  select trim(both '"' from value::text) into k from runner_settings where key='stocknews_api_key';
  for r in select id, code, date from news_events where rid is null order by id limit p_n loop
    update news_events set sent_at=now(), rid=net.http_get('https://stocknewsapi.com/api/v1?tickers='||r.code||'&items=10&date='||to_char(r.date-1,'MMDDYYYY')||'-'||to_char(r.date,'MMDDYYYY')||'&token='||k) where id=r.id;
    c := c+1;
  end loop;
  return c;
end $function$;
