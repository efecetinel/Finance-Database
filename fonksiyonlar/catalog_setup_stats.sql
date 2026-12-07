CREATE OR REPLACE FUNCTION public.catalog_setup_stats(p_setup integer)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
AS $function$ select stats from catalog_cache where setup_id=p_setup $function$;
