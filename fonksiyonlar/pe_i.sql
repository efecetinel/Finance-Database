CREATE OR REPLACE FUNCTION public.pe_i(v bigint)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$ select replace(to_char(v,'FM999,999,999'),',','.') $function$;
