CREATE OR REPLACE FUNCTION public.fpc(v numeric)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$ select case when v<0 then '−' else '' end||'%'||replace(abs(v)::text,'.',',') $function$;
