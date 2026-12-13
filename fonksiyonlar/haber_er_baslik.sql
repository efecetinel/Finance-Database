CREATE OR REPLACE FUNCTION public.haber_er_baslik(h jsonb, k text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$ select value from jsonb_each_text(coalesce(h,'{}'::jsonb)) where lower(key)=lower(k) limit 1 $function$;
