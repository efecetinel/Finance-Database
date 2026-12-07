CREATE OR REPLACE FUNCTION public.pead_v(t text, car double precision[], k integer)
 RETURNS double precision
 LANGUAGE sql
 IMMUTABLE
AS $function$
 select greatest(w.lo, least(w.hi, car[least(k, array_length(car,1))])) from pead_w w where w.tier=t and w.k = case when k<=4 then 4 when k<=19 then 19 else 59 end $function$;
