CREATE OR REPLACE FUNCTION public.sec_wa_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int;
begin
  -- İkinci SEC alanı: ağırlıklı ortalama hisse sayısı (us-gaap/WeightedAverageNumberOfSharesOutstandingBasic), 10 sn'de 5 istek (2026-11-11)
  update sec_wa_req q set req_id = net.http_get('https://data.sec.gov/api/xbrl/companyconcept/CIK'||q.cik||'/us-gaap/WeightedAverageNumberOfSharesOutstandingBasic.json',
     headers:='{"User-Agent":"<GIZLI>"}'::jsonb, timeout_milliseconds:=30000)
  where q.cik in (select q2.cik from sec_wa_req q2 left join net._http_response r on r.id=q2.req_id
                  where q2.req_id is null or r.status_code=429 or (r.id is null and q2.req_id < (select coalesce(max(id),0)-50 from net._http_response)) limit 5);
  get diagnostics n = row_count;
  insert into sec_wa_shares select q.cik, (u->>'end')::date, (u->>'val')::numeric, u->>'form', (u->>'filed')::date, u->>'fy', u->>'fp'
   from sec_wa_req q join net._http_response r on r.id=q.req_id and r.status_code=200, jsonb_array_elements(r.content::jsonb->'units'->'shares') u
   where not q.done on conflict do nothing;
  update sec_wa_req q set done=true from net._http_response r where r.id=q.req_id and r.status_code in (200,404) and not q.done;
  if n = 0 and not exists (select 1 from sec_wa_req where not done) then perform cron.unschedule('sec-wa'); end if;
  return n;
end $function$;
