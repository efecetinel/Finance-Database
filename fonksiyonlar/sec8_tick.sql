CREATE OR REPLACE FUNCTION public.sec8_tick()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare ua text := (select value from runner_settings where key='sec_ua'); r record; j jsonb; a jsonb;
begin
 for r in select q.url, q.cik, q.req, q.tries, h.status_code, h.content from sec8_q q join net._http_response h on h.id=q.req where not q.done loop
  if r.status_code=200 and r.content ~ '^\s*\{' then
   j := r.content::jsonb;
   a := coalesce(j->'filings'->'recent', j);
   insert into sec8k(cik,accession,form,filing_date,acc_time,items)
   select r.cik, x.v, a->'form'->>(x.i-1)::int, (a->'filingDate'->>(x.i-1)::int)::date,
     (a->'acceptanceDateTime'->>(x.i-1)::int)::timestamptz, a->'items'->>(x.i-1)::int
   from jsonb_array_elements_text(a->'accessionNumber') with ordinality x(v,i)
   where a->'form'->>(x.i-1)::int in ('8-K','8-K/A') and a->'items'->>(x.i-1)::int like '%2.02%'
     and (a->'filingDate'->>(x.i-1)::int)::date >= '2012-06-01'
   on conflict do nothing;
   if j ? 'filings' then
     insert into sec8_q(url,cik) select 'https://data.sec.gov/submissions/'||(f->>'name'), r.cik
     from jsonb_array_elements(j->'filings'->'files') f where (f->>'filingTo')::date >= '2012-06-01' on conflict do nothing;
   end if;
   update sec8_q set status=200, done=true where url=r.url;
  elsif (r.status_code=429 or r.status_code>=500) and r.tries<5 then
   update sec8_q set req=null, tries=tries+1 where url=r.url;
  else
   update sec8_q set status=r.status_code, done=true where url=r.url;
  end if;
 end loop;
 update sec8_q q set req = net.http_get(q.url, headers:=jsonb_build_object('User-Agent',ua), timeout_milliseconds:=60000)
  where q.url in (select url from sec8_q where req is null and not done limit 3);
end $function$;
