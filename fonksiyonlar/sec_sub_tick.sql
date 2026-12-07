CREATE OR REPLACE FUNCTION public.sec_sub_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int;
begin
  -- SEC submissions (Efe, 2026-11-11): 5 sn'de 5 istek
  update sec_sub s set done=true, status=x.status_code, fetched_at=now(),
    name=j->>'name', entity_type=j->>'entityType', sic=nullif(j->>'sic','')::int, sic_desc=j->>'sicDescription',
    state_inc=j->>'stateOfIncorporation', tickers=(select array_agg(t) from jsonb_array_elements_text(j->'tickers') t), former=(select array_agg(f->>'name') from jsonb_array_elements(j->'formerNames') f), biz_country=j->'addresses'->'business'->>'stateOrCountry',
    forms=(select array_agg(distinct f) from jsonb_array_elements_text(j->'filings'->'recent'->'form') f),
    form_counts=(select jsonb_object_agg(f,c) from (select f, count(*) c from jsonb_array_elements_text(j->'filings'->'recent'->'form') f where f in ('10-K','10-Q','20-F','40-F','6-K','N-2','10-K405','N-CSR','S-1','F-1','8-K') group by f) z)
  from net._http_response x cross join lateral (select case when x.status_code=200 then x.content::jsonb end j) jj
  where x.id=s.rid and not s.done and x.status_code in (200,404);
  update sec_sub q set rid = net.http_get('https://data.sec.gov/submissions/CIK'||lpad(q.cik::text,10,'0')||'.json',
     headers:='{"User-Agent":"<GIZLI>"}'::jsonb, timeout_milliseconds:=30000)
  where q.cik in (select q2.cik from sec_sub q2 left join net._http_response r on r.id=q2.rid
     where not q2.done and (q2.rid is null or r.status_code in (429,500,502,503) or (r.id is null and q2.rid < (select coalesce(max(id),0)-50 from net._http_response))) limit 15);
  get diagnostics n = row_count;
  if n = 0 and not exists (select 1 from sec_sub where not done) then perform cron.unschedule('sec-sub'); end if;
  return n;
end $function$;
