CREATE OR REPLACE FUNCTION public.db_total_size()
 RETURNS bigint
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$ SELECT pg_database_size(current_database())::bigint $function$;
