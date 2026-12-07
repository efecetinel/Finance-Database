CREATE OR REPLACE FUNCTION public.pe_sub_tick2(n integer DEFAULT 30)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET statement_timeout TO '0'
AS $function$
declare k int; ua text;
begin
  select value into ua from runner_settings where key='sec_ua';
  create temp table if not exists _r2 on commit drop as select q.cik, q.fname, r.status_code sc, r.content c from pe_sub_q2 q join net._http_response r on r.id=q.rid with no data;
  insert into _r2 select q.cik, q.fname, r.status_code, r.content from pe_sub_q2 q join net._http_response r on r.id=q.rid where not q.done;
  insert into pe_8k2(cik, acc, form, filing_date, accept_raw, items)
  select x.cik, a.v, f.v, d.v::date, t.v, it.v
  from (select cik, case when fname like '%submissions%' then c::jsonb else c::jsonb->'filings'->'recent' end j from _r2 where sc=200 and left(c,1)='{') x
  cross join lateral jsonb_array_elements_text(x.j->'form') with ordinality f(v,i)
  join lateral jsonb_array_elements_text(x.j->'items') with ordinality it(v,i) on it.i=f.i
  join lateral jsonb_array_elements_text(x.j->'accessionNumber') with ordinality a(v,i) on a.i=f.i
  join lateral jsonb_array_elements_text(x.j->'filingDate') with ordinality d(v,i) on d.i=f.i
  join lateral jsonb_array_elements_text(x.j->'acceptanceDateTime') with ordinality t(v,i) on t.i=f.i
  where f.v in ('8-K','8-K/A') and it.v like '%2.02%' on conflict do nothing;
  update pe_sub_q2 q set done=true, sc=r.sc from _r2 r where r.cik=q.cik and r.fname=q.fname and r.sc in (200,404);
  update pe_sub_q2 q set rid=null, tries=q.tries+1, sc=r.sc from _r2 r where r.cik=q.cik and r.fname=q.fname and r.sc not in (200,404);
  update pe_sub_q2 set done=true where tries>=5 and not done;
  update pe_sub_q2 set rid=null, tries=tries+1 where not done and rid is not null and rid < (select coalesce(max(id),0)-500 from net._http_response) and not exists (select 1 from net._http_response r where r.id=pe_sub_q2.rid);
  update pe_sub_q2 q set rid = net.http_get('https://data.sec.gov/submissions/'||q.fname, headers:=jsonb_build_object('User-Agent',ua), timeout_milliseconds:=30000)
  where (q.cik, q.fname) in (select cik, fname from pe_sub_q2 where not done and rid is null order by cik, fname limit n);
  get diagnostics k = row_count;
  if k=0 and not exists (select 1 from pe_sub_q2 where not done) then
    perform cron.unschedule('pe-sub2');
    insert into runner_settings(key,value) values ('pe_sub2_done', now()::text) on conflict (key) do update set value=excluded.value;
  end if;
  return k;
end $function$;
