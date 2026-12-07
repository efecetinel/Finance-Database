CREATE OR REPLACE FUNCTION public.tear_make(p_test bigint, p_k text, p_b text, p_bh text, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare s jsonb; tb jsonb;
begin
 with a as (select k, d, eq, inv from orb_eq where k in (p_k, p_b) union all select k, d, eq, inv from t150_all where k = p_b),
 m as (select k, to_char(d,'YYYY-MM') x, (array_agg(eq order by d desc))[1] eq, avg(inv) inv from a group by 1,2),
 n as (select k, x, eq/first_value(eq) over (partition by k order by x) eqn, eq/max(eq) over (partition by k order by x) - 1 dd, inv from m)
 select jsonb_build_object('x', (select jsonb_agg(x order by x) from n where k=p_k),
   'eq', (select jsonb_agg(round(eqn::numeric,4) order by x) from n where k=p_k),
   'dd', (select jsonb_agg(round(dd::numeric,4) order by x) from n where k=p_k),
   'pos', (select jsonb_agg(round(coalesce(inv,0)::numeric,3) order by x) from n where k=p_k),
   'beq', (select jsonb_agg(round(eqn::numeric,4) order by x) from n where k=p_b),
   'bdd', (select jsonb_agg(round(dd::numeric,4) order by x) from n where k=p_b)) into s;
 with a as (select k, d, eq, inv from orb_eq where k in (p_k, p_b) union all select k, d, eq, inv from t150_all where k = p_b),
 r as (select k, d, eq, inv, eq/lag(eq) over (partition by k order by d)-1 r, case when d<'2020-01-01' then 'ana' else 'kontrol' end p from a),
 dd as (select *, eq/max(eq) over (partition by k,p order by d)-1 ddv from r),
 mt as (select p, k, ((exp(sum(ln(greatest(1+r,1e-9))) filter (where r is not null)) ^ (252.0/count(r)))-1)*100 y, avg(r)/nullif(stddev(r),0)*sqrt(252) sh, min(ddv)*100 md, avg(inv)*100 iv from dd group by 1,2),
 f as (select p, k, case when y<0 then '−%'||replace(to_char(abs(y),'FM990.0'),'.',',') else '%'||replace(to_char(y,'FM990.0'),'.',',') end yy,
   case when sh<0 then '−'||replace(to_char(abs(sh),'FM90.00'),'.',',') else replace(to_char(sh,'FM90.00'),'.',',') end ss,
   '−%'||replace(to_char(abs(md),'FM990.0'),'.',',') mm, '%'||round(coalesce(iv,100)) ii from mt)
 select jsonb_agg(jsonb_build_object('title', case p when 'ana' then 'Tem 2013–2019 (ana dönem)' else '2020–Kas 2026 (kontrol dönemi)' end,
   'rows', jsonb_build_array(
     jsonb_build_array('Yıllık getiri', (select yy from f where f.p=q.p and k=p_b), (select yy from f where f.p=q.p and k=p_k)),
     jsonb_build_array('Sharpe', (select ss from f where f.p=q.p and k=p_b), (select ss from f where f.p=q.p and k=p_k)),
     jsonb_build_array('Max düşüş', (select mm from f where f.p=q.p and k=p_b), (select mm from f where f.p=q.p and k=p_k)),
     jsonb_build_array('Ort. pozisyon', (select ii from f where f.p=q.p and k=p_b), (select ii from f where f.p=q.p and k=p_k)))) order by p) into tb
 from (select distinct p from f) q;
 insert into test_tear(test_id, meta, series) values (p_test, jsonb_build_object('bh', p_bh, 'ctrl','2020-01','freq','aylık','note',p_note,'bucket',1,'tables',tb), s)
 on conflict (test_id) do update set meta=excluded.meta, series=excluded.series;
end $function$;
