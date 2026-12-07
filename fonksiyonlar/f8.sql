CREATE OR REPLACE FUNCTION public.f8(t text)
 RETURNS double precision
 LANGUAGE sql
 IMMUTABLE
AS $function$ select case when t ~ '^-?[0-9.]+(e[-+]?[0-9]+)?$' then t::float8 end $function$;
