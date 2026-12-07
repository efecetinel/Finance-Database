CREATE OR REPLACE FUNCTION public.av_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare k text; r record; n int := 0; c text;
begin
  select value into k from runner_settings where key='av_key';
  -- topla
  for r in select q.av_code, q.req, h.status_code, h.content from av_q q join net._http_response h on h.id=q.req where not q.done loop
    begin
      c := r.content;
      if c like '%Monthly Adjusted Time Series%' then
        update av_q set done=true, status='ok', data=(c::jsonb)->'Monthly Adjusted Time Series' where av_code=r.av_code;
      elsif c ilike '%rate limit%' or c ilike '%frequency%' or c ilike '%burst%' then
        update av_q set req=null, status='rate' where av_code=r.av_code;
      else
        update av_q set done=true, status=left(coalesce(c,'bos'),120) where av_code=r.av_code;
      end if;
    exception when others then update av_q set done=true, status='parse: '||left(sqlerrm,80) where av_code=r.av_code; end;
  end loop;
  -- gönder (en fazla 60 açık istek)
  for r in select av_code from av_q where not done and req is null limit greatest(0, least(1, 20 - (select count(*) from av_q where not done and req is not null))) loop
    update av_q set req = net.http_get('https://www.alphavantage.co/query?function=TIME_SERIES_MONTHLY_ADJUSTED&symbol='||r.av_code||'&apikey='||k) where av_code=r.av_code;
    n := n+1;
  end loop;
  if not exists (select 1 from av_q where not done) then perform cron.unschedule('av-q'); end if;
  return n;
end $function$;
