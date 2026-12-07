CREATE OR REPLACE FUNCTION public.sec_probe_parse()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
perform set_config('statement_timeout','0',true);
drop table if exists sec_probe_f;
create table sec_probe_f as
with j as materialized (select p.code, coalesce(r.content::jsonb->'filings'->'recent', r.content::jsonb) a from sec_probe p join net._http_response r on r.id=p.req_id),
f as materialized (select code, a->'form' fo, a->'filingDate' fd, a->'reportDate' rd from j)
select code, x.v form, (fd->>(x.i-1)::int)::date filing_date, nullif(rd->>(x.i-1)::int,'')::date report_date
from f, jsonb_array_elements_text(fo) with ordinality x(v,i)
where x.v in ('10-Q','10-K','10-K405','10-QT','10-KT');
end $function$;
