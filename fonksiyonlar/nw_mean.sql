CREATE OR REPLACE FUNCTION public.nw_mean(p_sql text, p_lag integer)
 RETURNS TABLE(n bigint, m double precision, t double precision)
 LANGUAGE plpgsql
AS $function$
-- p_sql: select i (sıra), y; ortalama ve Newey-West t
begin return query execute format($q$
 with x as (%s), mm as (select avg(y) m, count(*) nn from x where y is not null), u as (select i, y - mm.m u from x, mm where y is not null),
 g as (select gs.l, sum(a.u*b.u) s from generate_series(0,%s) gs(l) cross join u a join u b on b.i = a.i - gs.l group by gs.l)
 select mm.nn, mm.m, mm.m / (sqrt((select sum(case when g.l=0 then g.s else 2*(1-g.l::float8/(%s+1))*g.s end) from g))/mm.nn) from mm$q$, p_sql, p_lag, p_lag); end $function$;
