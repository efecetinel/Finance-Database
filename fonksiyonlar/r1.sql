CREATE OR REPLACE FUNCTION public.r1(x double precision, d integer DEFAULT 1)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ select round(x::numeric, d) $function$;
