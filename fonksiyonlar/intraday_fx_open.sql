CREATE OR REPLACE FUNCTION public.intraday_fx_open(_ts timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  select case extract(isodow from l) when 6 then false when 7 then l::time >= '17:00' when 5 then l::time < '17:00' else true end
  from (select _ts at time zone 'America/New_York' l) x $function$;
