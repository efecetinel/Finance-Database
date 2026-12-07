CREATE OR REPLACE FUNCTION public.snapi_step(n integer DEFAULT 2, cap integer DEFAULT 15000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare k int; used int;
begin
  create temp table _s on commit drop as select q.*, r.status_code sc, r.content c from snapi_req q join net._http_response r on r.id=q.rid;
  insert into snapi_ratings(ticker,typ,firm,prev_rating,cur_rating,prev_pt,cur_pt,dt,raw)
    select s.ticker, x->>'Type', x->>'Analyst Firm', x->>'Previous Rating', x->>'Current Rating', x->>'Previous Price Target', x->>'Current Price Target', (x->>'Datetime')::timestamptz, x
    from (select ticker, c::jsonb j from _s where sc=200 and left(btrim(c),1)='{') s cross join lateral jsonb_array_elements(coalesce(s.j->'data','[]'::jsonb)) x on conflict do nothing;
  insert into snapi_q(ticker,page) select s.ticker, g from (select ticker, page, c::jsonb j from _s where sc=200 and left(btrim(c),1)='{') s cross join lateral generate_series(2, least(coalesce((s.j->>'total_pages')::int,1),50)) g where s.page=1;
  insert into snapi_q(ticker,page,tries) select ticker,page,tries+1 from _s where (sc is null or sc in (429,500,502,503)) and tries<3;
  delete from net._http_response r using _s where r.id=_s.rid;
  delete from snapi_req q using _s where q.rid=_s.rid;
  select value::int into used from runner_settings where key='snapi_calls_tradelab';
  if used >= cap then return 0; end if;
  with nx as (delete from snapi_q where id in (select id from snapi_q order by page, id limit n) returning *)
  insert into snapi_req select id, ticker, page, tries, net.http_get('https://stocknewsapi.com/api/v1/ratings?tickers='||ticker||'&items=100&page='||page||'&token='||(select value from runner_settings where key='stocknews_api_key'), timeout_milliseconds:=20000) from nx;
  get diagnostics k = row_count;
  update runner_settings set value=(used+k)::text where key='snapi_calls_tradelab';
  return (select count(*) from snapi_q) + (select count(*) from snapi_req);
end $function$;
