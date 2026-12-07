CREATE OR REPLACE FUNCTION public.pead_v2(t text, a double precision[], kk integer)
 RETURNS double precision
 LANGUAGE sql
 IMMUTABLE
AS $function$
 select greatest(w.lo, least(w.hi, $2[least($3, array_length($2,1))])) from pead_w w where w.tier=$1 and w.k = case when $3<=4 then 4 when $3<=19 then 19 else 59 end $function$;
