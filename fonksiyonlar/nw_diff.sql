CREATE OR REPLACE FUNCTION public.nw_diff(p_sql text, p_lag integer)
 RETURNS TABLE(n_d bigint, n bigint, diff double precision, t double precision)
 LANGUAGE plpgsql
AS $function$
-- p_sql: select i (sıra), d (bool), y; döner: d grubu − diğerleri ortalama farkı ve Newey-West t
begin
  return query execute format($q$
  with x as (%s), m as (select avg(y) filter (where d) m1, avg(y) filter (where not d) m0, avg(d::int) p, count(*) nn, count(*) filter (where d) n1 from x where y is not null),
  u as (select x.i, case when x.d then (x.y-m.m1)/m.p else -(x.y-m.m0)/(1-m.p) end u from x, m where x.y is not null),
  g as (select gs.l, sum(a.u*b.u) s from generate_series(0,%s) gs(l) cross join u a join u b on b.i = a.i - gs.l group by gs.l)
  select m.n1, m.nn, m.m1-m.m0, (m.m1-m.m0)/ (sqrt((select sum(case when g.l=0 then g.s else 2*(1-g.l::float8/(%s+1))*g.s end) from g))/m.nn) from m$q$, p_sql, p_lag, p_lag);
end $function$;
