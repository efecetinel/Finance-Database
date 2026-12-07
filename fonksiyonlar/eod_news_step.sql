CREATE OR REPLACE FUNCTION public.eod_news_step()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
declare b jsonb;
begin
 select jsonb_agg(jsonb_build_object('key',ev_key,'code',code,'from',"from",'to',"to")) into b from (select * from eod_req where not sent and not exists (select 1 from eod_news_done d where d.ev_key=eod_req.ev_key) limit 20) z;
 if b is null then perform cron.unschedule('eodnews'); return; end if;
 update eod_req set sent=true where ev_key in (select x->>'key' from jsonb_array_elements(b) x);
 perform net.http_post(url:='https://tradelabb.lovable.app/api/public/eod-news', body:=jsonb_build_object('items',b),
  headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||(select trim(both '"' from value::text) from runner_settings where key='runner_token')), timeout_milliseconds:=120000);
end $function$;
