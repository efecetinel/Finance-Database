CREATE OR REPLACE FUNCTION public.trp(x double precision, d integer DEFAULT 1)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$ select case when x<0 then '−%' else '%' end || replace(to_char(abs(x)*100, 'FM9990.'||repeat('0',d)),'.',',') $function$;
