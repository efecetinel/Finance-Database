CREATE OR REPLACE FUNCTION public.cik_lu_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int;
begin
  -- SEC EDGAR isim araması ile CIK bulma (Efe, 2026-11-11): 5 sn'de 5 istek
  with r as (
    select c.symbol_id, c.q, h.value h, h.ord
    from cik_lu c join net._http_response x on x.id=c.rid and x.status_code=200
    cross join lateral jsonb_array_elements(x.content::jsonb->'hits'->'hits') with ordinality h(value, ord)
    where not c.done),
  best as (select distinct on (symbol_id) symbol_id, (h->>'_id')::bigint cik, h->'_source'->>'entity' entity,
      case when nm_norm(h->'_source'->>'entity') = nm_norm(q) then 'isim' else 'isim-başı' end how
    from r where nm_norm(h->'_source'->>'entity') = nm_norm(q)
       or (nm_norm(h->'_source'->>'entity') like nm_norm(q)||' %' and length(nm_norm(q)) >= 6)
    order by symbol_id, (nm_norm(h->'_source'->>'entity') = nm_norm(q)) desc, ord)
  update cik_lu c set cik=b.cik, entity=b.entity, how=b.how from best b where b.symbol_id=c.symbol_id;
  update cik_lu c set done=true from net._http_response x where x.id=c.rid and x.status_code in (200,404) and not c.done;
  update cik_lu q set rid = net.http_get('https://efts.sec.gov/LATEST/search-index?keysTyped='||replace(replace(q.q,'&','and'),' ','%20'),
     headers:='{"User-Agent":"<GIZLI>"}'::jsonb, timeout_milliseconds:=30000)
  where q.symbol_id in (select q2.symbol_id from cik_lu q2 left join net._http_response r on r.id=q2.rid
     where not q2.done and (q2.rid is null or r.status_code=429 or (r.id is null and q2.rid < (select coalesce(max(id),0)-50 from net._http_response))) limit 5);
  get diagnostics n = row_count;
  if n = 0 and not exists (select 1 from cik_lu where not done) then perform cron.unschedule('cik-lu'); end if;
  return n;
end $function$;
