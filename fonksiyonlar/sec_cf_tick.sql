CREATE OR REPLACE FUNCTION public.sec_cf_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int; r record;
begin
  -- SEC companyfacts (Efe, 2026-11-11): yalnız 2 alan saklanır; 5 sn'de 5 istek
  for r in select q.cik, x.status_code sc, case when x.status_code=200 then x.content::jsonb end j
           from sec_cf_q q join net._http_response x on x.id=q.rid where not q.done and x.status_code in (200,404) loop
    if r.j is not null then
      insert into sec_cc_shares(cik,d,shares,form,filed)
        select lpad(r.cik::text,10,'0'), (e->>'end')::date, (e->>'val')::numeric, e->>'form', (e->>'filed')::date
        from jsonb_array_elements(r.j->'facts'->'dei'->'EntityCommonStockSharesOutstanding'->'units'->'shares') e
        on conflict do nothing;
      insert into sec_wa_shares(cik,d,shares,form,filed,fy,fp)
        select lpad(r.cik::text,10,'0'), (e->>'end')::date, (e->>'val')::numeric, e->>'form', (e->>'filed')::date, e->>'fy', e->>'fp'
        from jsonb_array_elements(r.j->'facts'->'us-gaap'->'WeightedAverageNumberOfSharesOutstandingBasic'->'units'->'shares') e
        on conflict do nothing;
    end if;
    update sec_cf_q set done=true, status=r.sc,
      n_cc=coalesce(jsonb_array_length(r.j->'facts'->'dei'->'EntityCommonStockSharesOutstanding'->'units'->'shares'),0),
      n_wa=coalesce(jsonb_array_length(r.j->'facts'->'us-gaap'->'WeightedAverageNumberOfSharesOutstandingBasic'->'units'->'shares'),0)
     where cik=r.cik;
  end loop;
  update sec_cf_q q set rid = net.http_get('https://data.sec.gov/api/xbrl/companyfacts/CIK'||lpad(q.cik::text,10,'0')||'.json',
     headers:='{"User-Agent":"<GIZLI>"}'::jsonb, timeout_milliseconds:=60000)
  where q.cik in (select q2.cik from sec_cf_q q2 left join net._http_response x on x.id=q2.rid
     where not q2.done and (q2.rid is null or x.status_code in (429,500,502,503) or (x.id is null and q2.rid < (select coalesce(max(id),0)-50 from net._http_response))) limit 10);
  get diagnostics n = row_count;
  if n = 0 and not exists (select 1 from sec_cf_q where not done) then perform cron.unschedule('sec-cf'); end if;
  return n;
end $function$;
