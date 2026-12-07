CREATE OR REPLACE FUNCTION public.orb_metrics(p_prefix text)
 RETURNS TABLE(p text, k text, yillik numeric, sharpe numeric, maxdd numeric, yatirim numeric)
 LANGUAGE sql
AS $function$
with a as (select k, d, eq, inv from orb_eq where k like p_prefix||'%' union all select k,d,eq,inv from t150_all where k in ('IWM','SPY')),
r as (select k, d, eq, inv, eq/lag(eq) over (partition by k order by d)-1 r, case when d<'2020-01-01' then 'ana' else 'kontrol' end p from a),
dd as (select *, eq/max(eq) over (partition by k,p order by d)-1 ddv from r)
select p, k, round(((exp(sum(ln(greatest(1+r,1e-9))) filter (where r is not null)) ^ (252.0/count(r)))-1)::numeric*100,1),
 round((avg(r)/nullif(stddev(r),0)*sqrt(252))::numeric,3), round(min(ddv)::numeric*100,1), round(avg(inv)::numeric*100)
from dd group by 1,2 order by 1,2 $function$;
