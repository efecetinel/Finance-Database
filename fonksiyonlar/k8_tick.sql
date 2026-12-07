CREATE OR REPLACE FUNCTION public.k8_tick()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare ua text := (select value from runner_settings where key='sec_ua'); r record; j jsonb; d text; t text;
begin
 -- adım 1: index.json
 for r in select k.cik, k.accession, k.req1, h.status_code, h.content from k8_doc k join net._http_response h on h.id=k.req1 where k.st1 is null loop
  if r.status_code=200 and r.content ~ '^\s*\{' then
   j := r.content::jsonb->'directory'->'item';
   select x->>'name' into d from jsonb_array_elements(j) x where x->>'name' ~* 'ex-?99|dex99' and x->>'name' ~* '\.(htm|html|txt)$' order by x->>'name' limit 1;
   if d is null then
     select x->>'name' into d from jsonb_array_elements(j) x where x->>'name' ~* '\.(htm|html)$' and x->>'name' !~* 'index|^R[0-9]+\.htm' order by (x->>'size')::int desc nulls last limit 1;
   end if;
   update k8_doc set st1=200, doc=d, done=(d is null) where cik=r.cik and accession=r.accession;
  elsif (r.status_code=429 or r.status_code>=500 or r.status_code is null) and (select tries from k8_doc where cik=r.cik and accession=r.accession)<5 then
   update k8_doc set req1=null, tries=tries+1 where cik=r.cik and accession=r.accession;
  else
   update k8_doc set st1=coalesce(r.status_code,0), done=true where cik=r.cik and accession=r.accession;
  end if;
  delete from net._http_response where id=r.req1;
 end loop;
 -- adım 2: belge
 for r in select k.cik, k.accession, k.req2, h.status_code, h.content from k8_doc k join net._http_response h on h.id=k.req2 where k.st2 is null loop
  if r.status_code=200 then
   t := regexp_replace(r.content, '(?is)<(script|style)[^>]*>.*?</\1>', ' ', 'g');
   t := regexp_replace(t, '<[^>]+>', ' ', 'g');
   t := replace(replace(replace(replace(replace(t,'&nbsp;',' '),'&#160;',' '),'&amp;','&'),'&#8217;',''''),'&#8220;','"');
   t := regexp_replace(t, '&#?[a-z0-9]+;', ' ', 'gi');
   t := regexp_replace(t, '\s+', ' ', 'g');
   update k8_doc set st2=200, txt=left(trim(t),2500), done=true where cik=r.cik and accession=r.accession;
  elsif (r.status_code=429 or r.status_code>=500 or r.status_code is null) and (select tries from k8_doc where cik=r.cik and accession=r.accession)<5 then
   update k8_doc set req2=null, tries=tries+1 where cik=r.cik and accession=r.accession;
  else
   update k8_doc set st2=coalesce(r.status_code,0), done=true where cik=r.cik and accession=r.accession;
  end if;
  delete from net._http_response where id=r.req2;
 end loop;
 -- yeni istekler (en fazla 3)
 update k8_doc k set req2 = net.http_get('https://www.sec.gov/Archives/edgar/data/'||k.cik||'/'||replace(k.accession,'-','')||'/'||k.doc, headers:=jsonb_build_object('User-Agent',ua))
  where (k.cik,k.accession) in (select cik,accession from k8_doc where st1=200 and doc is not null and req2 is null and not done limit 2);
 update k8_doc k set req1 = net.http_get('https://www.sec.gov/Archives/edgar/data/'||k.cik||'/'||replace(k.accession,'-','')||'/index.json', headers:=jsonb_build_object('User-Agent',ua))
  where (k.cik,k.accession) in (select cik,accession from k8_doc where req1 is null and not done limit 1);
 if not exists (select 1 from k8_doc where not done) then perform cron.unschedule('k8'); end if;
end $function$;
