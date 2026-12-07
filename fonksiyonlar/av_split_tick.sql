CREATE OR REPLACE FUNCTION public.av_split_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare k text; r record; n int := 0;
begin
  select value into k from runner_settings where key='av_key';
  for r in select q.av_code, h.content from av_split_q q join net._http_response h on h.id=q.req where not q.done loop
    begin
      if r.content ilike '%burst%' or r.content ilike '%rate limit%' then update av_split_q set req=null, status='rate' where av_code=r.av_code;
      elsif r.content like '%"data"%' then update av_split_q set done=true, status='ok', data=(r.content::jsonb)->'data' where av_code=r.av_code;
      else update av_split_q set done=true, status=left(r.content,120) where av_code=r.av_code; end if;
    exception when others then update av_split_q set done=true, status='parse '||left(sqlerrm,60) where av_code=r.av_code; end;
  end loop;
  for r in select av_code from av_split_q where not done and req is null limit 1 loop
    update av_split_q set req=net.http_get('https://www.alphavantage.co/query?function=SPLITS&symbol='||r.av_code||'&apikey='||k) where av_code=r.av_code; n:=n+1;
  end loop;
  if not exists (select 1 from av_split_q where not done) then perform cron.unschedule('av-split'); end if;
  return n;
end $function$;
