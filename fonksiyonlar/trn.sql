CREATE OR REPLACE FUNCTION public.trn(x double precision)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$ select case when x<0 then '−' else '' end || replace(to_char(abs(x), 'FM990.00'),'.',',') $function$;
