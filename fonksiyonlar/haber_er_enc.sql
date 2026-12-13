CREATE OR REPLACE FUNCTION public.haber_er_enc(t text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$ select replace(replace(replace(replace(replace(t,'%','%25'),'&','%26'),' ','%20'),'''','%27'),',','%2C') $function$;
