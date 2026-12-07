CREATE OR REPLACE FUNCTION public.tr_isy_tick(n integer DEFAULT 6)
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare k int; inflight int;
begin
  insert into tr_isy(code, date, close, high, low, aof, vol_tl, adj_close, sermaye, pd, usdtry)
  select q.code, to_date(x->>'HGDG_TARIH','DD-MM-YYYY'), (x->>'HG_KAPANIS')::float8, (x->>'HG_MAX')::float8, (x->>'HG_MIN')::float8, (x->>'HG_AOF')::float8,
         (x->>'HG_HACIM')::float8, (x->>'HGDG_KAPANIS')::float8, (x->>'SERMAYE')::float8, (x->>'PD')::float8, (x->>'DD_DEGER')::float8
  from tr_isy_q q join net._http_response r on r.id=q.rid
  cross join lateral jsonb_array_elements(case when r.status_code=200 and left(r.content,1)='{' then coalesce(r.content::jsonb->'value','[]'::jsonb) else '[]'::jsonb end) x
  where not q.done and r.status_code=200
  on conflict do nothing;
  update tr_isy_q q set done=true, sc=r.status_code,
    nrows = case when left(r.content,1)='{' then coalesce(jsonb_array_length(r.content::jsonb->'value'),0) else 0 end
  from net._http_response r where r.id=q.rid and not q.done and r.status_code=200;
  update tr_isy_q q set rid=null, tries=tries+1, sc=r.status_code
  from net._http_response r where r.id=q.rid and not q.done and (r.status_code is null or r.status_code<>200);
  update tr_isy_q set done=true where tries>=4 and not done;
  select count(*) into inflight from tr_isy_q q where not done and rid is not null and not exists (select 1 from net._http_response r where r.id=q.rid);
  update tr_isy_q q set rid = net.http_get('https://www.isyatirim.com.tr/_layouts/15/Isyatirim.Website/Common/Data.aspx/HisseTekil?hisse='||q.code||'&startdate=01-01-2010&enddate=20-11-2026', timeout_milliseconds:=150000)
   where q.code in (select code from tr_isy_q where not done and rid is null order by code limit greatest(n-inflight,0));
  get diagnostics k = row_count;
  return k;
end $function$;
