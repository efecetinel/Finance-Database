CREATE OR REPLACE FUNCTION public.tests_no_delete()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN RAISE EXCEPTION 'tests tablosundan satır silinemez'; END $function$;
