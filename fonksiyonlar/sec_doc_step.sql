CREATE OR REPLACE FUNCTION public.sec_doc_step(n integer DEFAULT 8)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare k int;
begin
  create temp table if not exists _fin on commit drop as select q.*, r.status_code sc, r.content c from sec_qreq q join net._http_response r on r.id=q.rid with no data;
  insert into _fin select q.*, r.status_code, r.content from sec_qreq q join net._http_response r on r.id=q.rid;
  -- main
  update sec_doc d set main_done=true, main_txt = (select left(substr(t, coalesce(nullif(p,0),1)), 3000) from (select sec_clean(f.c) t) a cross join lateral (select greatest(position('Emerging growth company' in a.t),1) e) b cross join lateral (select e + coalesce(nullif(position('Item' in substr(a.t,e)),0),1) - 1 p) c2)
   from _fin f where f.kind='main' and f.sc=200 and d.acc=f.acc;
  -- idx
  update sec_doc d set idx_done=true, ex_name = (select x->>'name' from jsonb_array_elements(case when left(f.c,1)='{' then f.c::jsonb->'directory'->'item' else '[]'::jsonb end) x
      where x->>'name' ~* 'ex-?_?99[-_.]?0?1([^0-9]|$)' and x->>'name' ~* '\.html?$' order by x->>'name' limit 1)
   from _fin f where f.kind='idx' and f.sc=200 and d.acc=f.acc;
  insert into sec_q(acc,kind,url) select d.acc,'ex','https://www.sec.gov/Archives/edgar/data/'||d.cik||'/'||replace(d.acc,'-','')||'/'||d.ex_name
   from sec_doc d join _fin f on f.acc=d.acc and f.kind='idx' and f.sc=200 where d.ex_name is not null;
  -- ex
  update sec_doc d set ex_done=true, ex_txt=left(sec_clean(f.c),2500) from _fin f where f.kind='ex' and f.sc=200 and d.acc=f.acc;
  -- kalıcı hata: işaretle
  update sec_doc d set main_done = main_done or f.kind='main', idx_done = idx_done or f.kind='idx', ex_done = ex_done or f.kind='ex'
   from _fin f where d.acc=f.acc and f.sc is not null and f.sc not in (200,429,403,503);
  -- geçici hata: tekrar kuyruğa
  insert into sec_q(acc,kind,url,tries) select acc,kind,url,tries+1 from _fin where (sc is null or sc in (429,403,503)) and tries<3;
  delete from net._http_response r using _fin f where r.id=f.rid;
  delete from sec_qreq q using _fin f where q.rid=f.rid;
  with nx as (delete from sec_q where id in (select id from sec_q order by id limit n) returning *)
  insert into sec_qreq select id, acc, kind, url, tries, net.http_get(url:=url, headers:=jsonb_build_object('User-Agent','TradeLab Efe Cetinel efe.cetinel@gmail.com'), timeout_milliseconds:=20000) from nx;
  select count(*) into k from sec_q; return k + (select count(*) from sec_qreq);
end $function$;
