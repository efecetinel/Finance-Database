CREATE OR REPLACE FUNCTION public.gap_news_tick(p_n integer DEFAULT 5)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare k text; r record; c int:=0;
begin
 update gap_news e set status=h.status_code, items=case when h.status_code=200 then coalesce((h.content::jsonb)->'data','[]'::jsonb) end from net._http_response h where h.id=e.rid and e.status is null;
 update gap_news set rid=null, status=null where status is not null and status<>200;
 select trim(both '"' from value::text) into k from runner_settings where key='stocknews_api_key';
 for r in select id, code, date from gap_news where rid is null order by id limit p_n loop
  update gap_news set rid=net.http_get('https://stocknewsapi.com/api/v1?tickers='||split_part(r.code,'_',1)||'&items=10&date='||to_char(r.date-1,'MMDDYYYY')||'-'||to_char(r.date,'MMDDYYYY')||'&token='||k) where id=r.id;
  c:=c+1;
 end loop; return c;
end $function$;
