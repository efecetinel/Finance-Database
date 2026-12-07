CREATE OR REPLACE FUNCTION public.pf_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; n int := 0;
begin
  for r in select q.cik, h.status_code, h.content from pf_q q join net._http_response h on h.id=q.req where not q.done loop
    begin
      if r.status_code=200 then update pf_q set done=true, status='ok', data=(r.content::jsonb)->'units'->'USD' where cik=r.cik;
      elsif r.status_code in (429,500,502,503) then update pf_q set req=null, status='tekrar' where cik=r.cik;
      else update pf_q set done=true, status='http '||r.status_code where cik=r.cik; end if;
    exception when others then update pf_q set done=true, status='parse' where cik=r.cik; end;
  end loop;
  for r in select cik from pf_q where not done and req is null limit 4 loop
    update pf_q set req=net.http_get('https://data.sec.gov/api/xbrl/companyconcept/CIK'||lpad(r.cik::text,10,'0')||'/dei/EntityPublicFloat.json',
       headers:=jsonb_build_object('User-Agent','<GIZLI>')) where cik=r.cik; n:=n+1;
  end loop;
  if not exists (select 1 from pf_q where not done) then perform cron.unschedule('pf-q'); end if;
  return n;
end $function$;
