CREATE OR REPLACE FUNCTION public.t71_step()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
declare r record; j jsonb; k text;
begin
 select trim(both '"' from value::text) into k from runner_settings where key='stocknews_api_key';
 -- parse finished
 for r in select q.*, x.content, x.status_code from t71_req q join net._http_response x on x.id=q.rid where not q.done loop
   if r.status_code=200 and left(r.content,1)='{' then
     j := r.content::jsonb;
     insert into t71_news select r.dt, array(select jsonb_array_elements_text(e->'tickers')), (e->>'date')::timestamptz, e->>'title', e->>'source_name', e->>'news_url'
       from jsonb_array_elements(coalesce(j->'data','[]'::jsonb)) e;
     update t71_req set done=true, total=(j->>'total_pages')::int where id=r.id;
     if coalesce((j->>'total_pages')::int,1) > r.page and r.page < 10 then
       insert into t71_req(dt,pd,chunk,page,tickers) values (r.dt,r.pd,r.chunk,r.page+1,r.tickers);
     end if;
   else
     if r.status_code in (429,500,502,503,504) then update t71_req set rid=null, sent_at=null where id=r.id; else update t71_req set done=true, total=-r.status_code where id=r.id; end if;
   end if;
 end loop;
 -- send one
 select * into r from t71_req where rid is null and not done order by id limit 1;
 if found then
   update t71_req set rid = net.http_get('https://stocknewsapi.com/api/v1?tickers='||r.tickers||'&items=100&page='||r.page||'&date='||to_char(r.pd,'MMDDYYYY')||'-'||to_char(r.dt,'MMDDYYYY')||'&token='||k), sent_at=now() where id=r.id;
   update runner_settings set value=(value::int+1)::text where key='snapi_calls_tradelab';
 else
   perform cron.unschedule('t71');
 end if;
end $function$;
