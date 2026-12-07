CREATE OR REPLACE FUNCTION public.sec_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$ begin perform sec_parse(); return sec_send(40); end $function$;
