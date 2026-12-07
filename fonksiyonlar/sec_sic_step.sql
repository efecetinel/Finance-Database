CREATE OR REPLACE FUNCTION public.sec_sic_step()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare k int;
begin
  insert into sec_sic(cik, sic, sic_desc, name, tickers, former)
  select q.cik, nullif(j->>'sic','')::int, j->>'sicDescription', j->>'name',
    array(select jsonb_array_elements_text(j->'tickers')), array(select x->>'name' from jsonb_array_elements(j->'formerNames') x)
  from sec_req q join net._http_response r on r.id=q.rid cross join lateral (select r.content::jsonb j) z
  where r.status_code=200 on conflict (cik) do nothing;
  delete from sec_req q using net._http_response r where r.id=q.rid and (r.status_code<>429 or exists (select 1 from sec_sic s where s.cik=q.cik));
  with f as (delete from sec_req q using net._http_response r where r.id=q.rid and r.status_code=429
             and q.cik = (select q2.cik from sec_req q2 join net._http_response r2 on r2.id=q2.rid where r2.status_code=429 order by r2.created limit 1) returning q.cik)
  insert into sec_req select net.http_get(url:='https://data.sec.gov/submissions/CIK'||lpad(cik::text,10,'0')||'.json', headers:=jsonb_build_object('User-Agent','TradeLab research efe.cetinel@gmail.com','Accept-Encoding','gzip, deflate')), cik from (select distinct cik from f) x;
  select count(*) into k from sec_req; return k;
end $function$;
