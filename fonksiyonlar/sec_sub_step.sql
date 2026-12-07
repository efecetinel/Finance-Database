CREATE OR REPLACE FUNCTION public.sec_sub_step(n integer DEFAULT 6)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare k int;
begin
  insert into sec_8k(cik, acc, form, filing_date, accept_ts, accept_raw, items, doc)
  with src as materialized (select q.cik, r.content from sec_sub_req q join net._http_response r on r.id=q.rid where r.status_code=200 and left(r.content,1)='{'),
  js as materialized (select cik, content::jsonb->'filings'->'recent' j from src)
  select cik, j->'accessionNumber'->>(i::int-1), f, (j->'filingDate'->>(i::int-1))::date,
    (j->'acceptanceDateTime'->>(i::int-1))::timestamptz, j->'acceptanceDateTime'->>(i::int-1), j->'items'->>(i::int-1), j->'primaryDocument'->>(i::int-1)
  from js cross join lateral jsonb_array_elements_text(j->'form') with ordinality t(f,i)
  where f in ('8-K') on conflict do nothing;
  insert into sec_sub_todo select q.cik from sec_sub_req q join net._http_response r on r.id=q.rid where coalesce(r.status_code,0)<>200 or left(r.content,1)<>'{' on conflict do nothing;
  delete from sec_sub_req q using net._http_response r where r.id=q.rid;
  with nx as (delete from sec_sub_todo where cik in (select cik from sec_sub_todo order by cik limit n) returning cik)
  insert into sec_sub_req select cik, net.http_get(url:='https://data.sec.gov/submissions/CIK'||lpad(cik::text,10,'0')||'.json', headers:=jsonb_build_object('User-Agent','TradeLab Efe Cetinel efe.cetinel@gmail.com')) from nx;
  select count(*) into k from sec_sub_todo; return k + (select count(*) from sec_sub_req);
end $function$;
