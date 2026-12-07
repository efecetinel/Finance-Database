CREATE OR REPLACE FUNCTION public.arr_median(a double precision[])
 RETURNS double precision
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select percentile_cont(0.5) within group (order by x) from unnest(a) x $function$;
