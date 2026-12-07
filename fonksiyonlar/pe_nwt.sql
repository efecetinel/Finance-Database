CREATE OR REPLACE FUNCTION public.pe_nwt(x double precision[])
 RETURNS double precision
 LANGUAGE sql
 IMMUTABLE
AS $function$
 with a as (select v, ord from unnest(x) with ordinality t(v,ord)),
 m as (select avg(v) mu, count(*)::float n from a),
 g0 as (select sum((a.v-m.mu)^2)/max(m.n) g0 from a cross join m),
 g1 as (select sum((a1.v-m.mu)*(a2.v-m.mu))/max(m.n) g1 from a a1 join a a2 on a2.ord=a1.ord+1 cross join m)
 select m.mu/sqrt((g0.g0+coalesce(g1.g1,0))/m.n) from m, g0, g1 $function$;
