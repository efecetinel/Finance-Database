CREATE OR REPLACE FUNCTION public.av_chk_tick()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare k text := (select value from runner_settings where key='av_key'); r record; j jsonb;
begin
 for r in select q.symbol_id, q.req, h.status_code, h.content from av_chk_q q join net._http_response h on h.id=q.req where not q.done loop
  if r.status_code=200 and r.content ~ '^\s*\{' then
   j := r.content::jsonb -> 'Time Series (Daily)';
   if j is not null then
    update ev_chk c set av_close=(j->c.date::text->>'4. close')::float8, av_pc=(j->c.pdate::text->>'4. close')::float8 where c.symbol_id=r.symbol_id;
   end if;
   update av_chk_q set status=200, done=true where symbol_id=r.symbol_id;
  elsif r.status_code=429 or r.status_code>=500 then
   update av_chk_q set req=null where symbol_id=r.symbol_id;
  else
   update av_chk_q set status=r.status_code, done=true where symbol_id=r.symbol_id;
  end if;
  delete from net._http_response where id=r.req;
 end loop;
 update av_chk_q set req = net.http_get('https://www.alphavantage.co/query?function=TIME_SERIES_DAILY&outputsize=full&symbol='||tk||'&apikey='||k)
  where symbol_id = (select symbol_id from av_chk_q where req is null limit 1);
 if not exists (select 1 from av_chk_q where not done) then perform cron.unschedule('av-chk'); end if;
end $function$;
