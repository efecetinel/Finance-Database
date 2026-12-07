CREATE OR REPLACE FUNCTION public.sec_send(p_n integer DEFAULT 40)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int;
begin
  insert into sec_req(cik,fname) select distinct cik, 'CIK'||cik||'.json' from fund_snapshot where cik ~ '^\d{10}$' on conflict do nothing;
  with t as (select id, cik, fname from sec_req where req_id is null order by id limit p_n)
  update sec_req r set req_id = net.http_get('https://data.sec.gov/submissions/'||t.fname,
      headers:='{"User-Agent":"<GIZLI>"}'::jsonb, timeout_milliseconds:=30000)
  from t where r.id=t.id;
  get diagnostics n = row_count; return n;
end $function$;
