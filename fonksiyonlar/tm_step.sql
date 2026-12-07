CREATE OR REPLACE FUNCTION public.tm_step()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
begin
  insert into tm_raw select q.ym, r.content::jsonb from tm_req2 q join net._http_response r on r.id=q.rid where r.status_code=200 and left(btrim(r.content),1)='{' on conflict do nothing;
  insert into tm_todo select q.ym from tm_req2 q join net._http_response r on r.id=q.rid where not (r.status_code=200 and left(btrim(r.content),1)='{');
  delete from tm_req2 q using net._http_response r where r.id=q.rid;
  with nx as (delete from tm_todo where ym = (select min(ym) from tm_todo) returning ym)
  insert into tm_req2 select ym, net.http_get('https://stocknewsapi.com/api/v1/top-mention?date='||to_char(ym,'MMDDYYYY')||'-'||to_char((ym + interval '1 month' - interval '1 day'),'MMDDYYYY')||'&token='||(select value from runner_settings where key='stocknews_api_key'), timeout_milliseconds:=30000) from nx;
  return (select count(*) from tm_todo)+(select count(*) from tm_req2);
end $function$;
