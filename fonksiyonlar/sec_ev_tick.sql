CREATE OR REPLACE FUNCTION public.sec_ev_tick()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare ua text := (select value from runner_settings where key='sec_ua'); r record; j jsonb;
begin
 for r in select q.cik, q.req, h.status_code, h.content from sec_ev_q q join net._http_response h on h.id=q.req where not q.done loop
  if r.status_code=200 and r.content ~ '^\s*\{' then
   j := r.content::jsonb -> 'filings';
   insert into sec_ev_f(cik, accession, form, filing_date, acc_time, items, descr)
   select r.cik, a.v, j->'recent'->'form'->>(a.i-1)::int, (j->'recent'->'filingDate'->>(a.i-1)::int)::date,
    (j->'recent'->'acceptanceDateTime'->>(a.i-1)::int)::timestamptz, j->'recent'->'items'->>(a.i-1)::int, j->'recent'->'primaryDocDescription'->>(a.i-1)::int
   from jsonb_array_elements_text(j->'recent'->'accessionNumber') with ordinality a(v,i)
   where (j->'recent'->'filingDate'->>(a.i-1)::int)::date >= '2018-12-01'
   on conflict do nothing;
   update sec_ev_q set status=200, done=true, extra_pages=jsonb_array_length(j->'files') where cik=r.cik;
  elsif (r.status_code=429 or r.status_code>=500) and (select tries from sec_ev_q where cik=r.cik)<5 then
   update sec_ev_q set req=null, tries=tries+1 where cik=r.cik;
  else
   update sec_ev_q set status=r.status_code, done=true where cik=r.cik;
  end if;
  delete from net._http_response where id=r.req;
 end loop;
 update sec_ev_q q set req = net.http_get('https://data.sec.gov/submissions/CIK'||lpad(q.cik::text,10,'0')||'.json', headers:=jsonb_build_object('User-Agent',ua))
  where q.cik in (select cik from sec_ev_q where req is null limit 3);
 if not exists (select 1 from sec_ev_q where not done) then perform cron.unschedule('sec-ev'); end if;
end $function$;
