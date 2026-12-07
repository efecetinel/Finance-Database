CREATE OR REPLACE FUNCTION public.last_closed_day()
 RETURNS date
 LANGUAGE sql
 STABLE
AS $function$
  select case when (now() at time zone 'America/New_York')::time >= '18:00' then (now() at time zone 'America/New_York')::date
              else (now() at time zone 'America/New_York')::date - 1 end $function$;
