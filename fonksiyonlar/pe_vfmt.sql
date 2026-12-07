CREATE OR REPLACE FUNCTION public.pe_vfmt(v double precision, k text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
 select case when k='x' then replace(to_char(round(v::numeric,2),'FM9990.00'),'.',',')||'x' else pe_p(v*100) end $function$;
