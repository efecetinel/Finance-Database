CREATE OR REPLACE FUNCTION public.yr_tab(keys text[])
 RETURNS TABLE(k text, yr integer, ret double precision)
 LANGUAGE sql
AS $function$
 with a as (select k, d, eq from orb_eq where k = any(keys) union all select k,d,eq from t150_all where k = any(keys) and d>='2013-07-01'),
 y as (select k, extract(year from d)::int yr, (array_agg(eq order by d desc))[1] e1, (array_agg(eq order by d))[1] e0 from a group by 1,2)
 select k, yr, case when lag(e1) over (partition by k order by yr) is null then e1/e0-1 else e1/lag(e1) over (partition by k order by yr)-1 end from y $function$;
