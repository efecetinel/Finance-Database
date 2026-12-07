CREATE OR REPLACE FUNCTION public.intraday_px(x real)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
AS $function$ select trim_scale(round(x::float8::numeric, 6)) $function$;
