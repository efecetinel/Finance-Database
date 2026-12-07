CREATE OR REPLACE FUNCTION public.mc_eod_parse()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int;
begin
  update mc_eodq q set eod0 = s.e0, eod1 = s.e1 from (
    select q2.symbol_id, q2.year,
      (select (j.value->>'value')::float8 from jsonb_each(h.content::jsonb) j where abs((j.value->>'date')::date - q2.d0) <= 7 order by abs((j.value->>'date')::date - q2.d0) limit 1) e0,
      (select (j.value->>'value')::float8 from jsonb_each(h.content::jsonb) j where q2.d1 is not null and abs((j.value->>'date')::date - q2.d1) <= 7 order by abs((j.value->>'date')::date - q2.d1) limit 1) e1
    from mc_eodq q2 join net._http_response h on h.id=q2.req and h.status_code=200 and h.content like '{"0"%') s
  where q.symbol_id=s.symbol_id and q.year=s.year and q.eod0 is null;
  get diagnostics n=row_count; return n;
end $function$;
