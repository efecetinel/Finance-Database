CREATE OR REPLACE FUNCTION public.sec_parse()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; a jsonb; c jsonb; n int := 0;
begin
  for r in select q.id, q.cik, q.fname, h.status_code, h.content from sec_req q join net._http_response h on h.id=q.req_id where not q.parsed loop
    update sec_req set parsed=true, status=r.status_code where id=r.id;
    if r.status_code <> 200 then continue; end if;
    c := r.content::jsonb;
    a := coalesce(c->'filings'->'recent', c);
    insert into sec_filings(cik,form,filing_date,report_date)
    select r.cik, x.v, (a->'filingDate'->>(x.i-1)::int)::date, nullif(a->'reportDate'->>(x.i-1)::int,'')::date
    from jsonb_array_elements_text(a->'form') with ordinality x(v,i)
    where x.v in ('10-Q','10-K','10-K405','10-QT','10-KT') and nullif(a->'reportDate'->>(x.i-1)::int,'') is not null
    on conflict do nothing;
    if c ? 'filings' then
      insert into sec_req(cik,fname) select r.cik, f->>'name' from jsonb_array_elements(coalesce(c->'filings'->'files','[]')) f
      where (f->>'filingTo') >= '1999-01-01' on conflict do nothing;
    end if;
    n := n + 1;
  end loop;
  return n;
end $function$;
