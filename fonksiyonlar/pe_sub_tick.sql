CREATE OR REPLACE FUNCTION public.pe_sub_tick(n integer DEFAULT 6)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET statement_timeout TO '0'
AS $function$
declare k int; ua text;
begin
  select value into ua from runner_settings where key='sec_ua';
  create temp table if not exists _r on commit drop as select q.cik, q.fname, r.status_code sc, r.content c from pe_sub_q q join net._http_response r on r.id=q.rid with no data;
  insert into _r select q.cik, q.fname, r.status_code, r.content from pe_sub_q q join net._http_response r on r.id=q.rid where not q.done;
  insert into pe_8k(cik, acc, filing_date, accept_raw, items)
  select x.cik, j->'accessionNumber'->>(i::int-1), (j->'filingDate'->>(i::int-1))::date, j->'acceptanceDateTime'->>(i::int-1), j->'items'->>(i::int-1)
  from (select cik, case when fname like '%submissions%' then c::jsonb else c::jsonb->'filings'->'recent' end j from _r where sc=200 and left(c,1)='{') x
  cross join lateral jsonb_array_elements_text(j->'form') with ordinality t(f,i)
  where f='8-K' and coalesce(j->'items'->>(i::int-1),'') like '%2.02%' on conflict do nothing;
  insert into pe_sub_q(cik, fname)
  select x.cik, fl->>'name' from (select cik, c::jsonb->'filings'->'files' fs from _r where sc=200 and left(c,1)='{' and fname not like '%submissions%') x
  cross join lateral jsonb_array_elements(coalesce(fs,'[]'::jsonb)) fl where (fl->>'filingTo')::date >= '2004-08-01' on conflict do nothing;
  update pe_sub_q q set done=true, sc=r.sc from _r r where r.cik=q.cik and r.fname=q.fname and r.sc in (200,404);
  update pe_sub_q q set rid=null, tries=q.tries+1, sc=r.sc from _r r where r.cik=q.cik and r.fname=q.fname and r.sc not in (200,404);
  update pe_sub_q set done=true where tries>=5 and not done;
  update pe_sub_q set rid=null, tries=tries+1 where not done and rid is not null and rid < (select coalesce(max(id),0)-300 from net._http_response) and not exists (select 1 from net._http_response r where r.id=pe_sub_q.rid);
  update pe_sub_q q set rid = net.http_get('https://data.sec.gov/submissions/'||q.fname, headers:=jsonb_build_object('User-Agent',ua), timeout_milliseconds:=30000)
  where (q.cik, q.fname) in (select cik, fname from pe_sub_q where not done and rid is null order by cik, fname limit n);
  get diagnostics k = row_count;
  if k=0 and not exists (select 1 from pe_sub_q where not done) then
    perform cron.unschedule('pe-sub');
    insert into runner_settings(key,value) values ('pe_sub_done', now()::text) on conflict (key) do update set value=excluded.value;
  end if;
  return k;
end $function$;
