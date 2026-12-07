CREATE OR REPLACE FUNCTION public.tr_cap_tick(n integer DEFAULT 2)
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare k int;
begin
  -- yanıtları işle
  insert into tr_capinc(code, tarih, bedelli, bedelli_nominal, diger, bedelsiz_ik, bedelsiz_tem, sermaye)
  select q.code, nullif(x->>'tarih','')::timestamp::date, nullif(x->>'bedelliOran','')::numeric, nullif(x->>'bedelliNominalTutar','')::numeric, nullif(x->>'diger','')::numeric, nullif(x->>'bedelsizIKOran','')::numeric, nullif(x->>'bedelsizTemettuOran','')::numeric, nullif(x->>'bolunmeSonrasiSermaye','')::numeric
  from tr_cap_q q join net._http_response r on r.id=q.rid
  cross join lateral (select replace(substring(r.content from '\\"rows\\":(\[[^\]]*\])'), '\"', '"')::jsonb j) p
  cross join lateral jsonb_array_elements(coalesce(p.j,'[]'::jsonb)) x
  where not q.done and r.status_code=200 and nullif(x->>'tarih','') is not null on conflict do nothing;
  update tr_cap_q q set done=true, sc=r.status_code, nrows=coalesce(jsonb_array_length(replace(substring(r.content from '\\"rows\\":(\[[^\]]*\])'), '\"', '"')::jsonb),0)
   from net._http_response r where r.id=q.rid and not q.done and r.status_code in (200,404);
  update tr_cap_q q set rid=null, tries=tries+1, sc=r.status_code from net._http_response r where r.id=q.rid and not q.done and r.status_code not in (200,404);
  update tr_cap_q set done=true where tries>=4 and not done;
  update tr_cap_q q set rid = net.http_get('https://ekofin.net/sirket/detay/'||q.code||'/sermaye-arttirimlari', headers:='{"User-Agent":"Mozilla/5.0"}'::jsonb, timeout_milliseconds:=30000)
   where q.code in (select code from tr_cap_q where not done and rid is null order by code limit n);
  get diagnostics k = row_count;
  if k=0 and not exists (select 1 from tr_cap_q where not done) then perform cron.unschedule('tr-cap'); end if;
  return k;
end $function$;
