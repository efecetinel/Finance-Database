CREATE OR REPLACE FUNCTION public.pe_n(v double precision)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
 select case when round(v::numeric,1)<0 then '−'||replace(to_char(abs(round(v::numeric,1)),'FM9990.0'),'.',',') else replace(to_char(round(v::numeric,1),'FM9990.0'),'.',',') end $function$;
