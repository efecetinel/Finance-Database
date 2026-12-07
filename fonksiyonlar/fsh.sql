CREATE OR REPLACE FUNCTION public.fsh(v numeric)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$ select case when v<0 then '−' else '' end||replace(abs(round(v,2))::text,'.',',') $function$;
