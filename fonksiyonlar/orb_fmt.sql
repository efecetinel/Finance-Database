CREATE OR REPLACE FUNCTION public.orb_fmt(p_k text)
 RETURNS text
 LANGUAGE sql
AS $function$
 select string_agg(p||': %'||replace(yillik::text,'.',',')||' ('||replace(round(sharpe,2)::text,'.',',')||')', ', ' order by p) from orb_metrics(split_part(p_k,'_',1)||'_') where k=p_k $function$;
