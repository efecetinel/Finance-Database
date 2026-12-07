CREATE OR REPLACE FUNCTION public.nm_norm(t text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
 select trim(regexp_replace(regexp_replace(regexp_replace(lower(coalesce(t,'')), '[^a-z0-9 ]', ' ', 'g'),
   '\m(the|inc|incorporated|corp|corporation|co|company|ltd|limited|plc|llc|lp|l p|sa|nv|ag|class [a-z]|common stock|ordinary shares|new|de|holdings?|group)\M', ' ', 'g'), '\s+', ' ', 'g')) $function$;
