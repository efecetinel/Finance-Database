CREATE OR REPLACE FUNCTION public.lbl_all_tick()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare k text := (select value from runner_settings where key='anthropic_api_key');
 sys text := (select value from runner_settings where key='lbl_system'); r record; j jsonb; t text;
begin
 for r in select l.symbol_id, l.date, l.req, h.status_code, h.content from lbl_all l join net._http_response h on h.id=l.req where l.status is null loop
  if r.status_code=200 then
   j := r.content::jsonb;
   t := (select string_agg(c->>'text','') from jsonb_array_elements(j->'content') c where c->>'type'='text');
   begin
    update lbl_all set status=200, raw=t, usage=j->'usage', out = case when t ~ '\{' then substring(t from '(?s)\{.*\}')::jsonb end
    where symbol_id=r.symbol_id and date=r.date;
   exception when others then
    update lbl_all set status=200, raw=t, usage=j->'usage' where symbol_id=r.symbol_id and date=r.date;
   end;
  elsif (r.status_code in (429,529) or r.status_code>=500 or r.status_code is null) then
   update lbl_all set req=null, tries=tries+1 where symbol_id=r.symbol_id and date=r.date;
  else
   update lbl_all set status=r.status_code, raw=left(r.content,500) where symbol_id=r.symbol_id and date=r.date;
  end if;
  delete from net._http_response where id=r.req;
 end loop;
 update lbl_all l set req = net.http_post(
   url:='https://api.anthropic.com/v1/messages',
   body:=jsonb_build_object('model','claude-sonnet-5-5','max_tokens',2000,'system',sys,
     'messages',jsonb_build_array(jsonb_build_object('role','user','content',l.prompt))),
   headers:=jsonb_build_object('x-api-key',k,'anthropic-version','2023-06-01','content-type','application/json'),
   timeout_milliseconds:=120000)
 where (l.symbol_id,l.date) in (select symbol_id,date from lbl_all where req is null and status is null and tries<5 limit 2);
 if not exists (select 1 from lbl_all where status is null and tries<5) then perform cron.unschedule('lbl-all'); end if;
end $function$;
