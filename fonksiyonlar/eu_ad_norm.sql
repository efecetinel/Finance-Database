CREATE OR REPLACE FUNCTION public.eu_ad_norm(t text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select btrim(regexp_replace(regexp_replace(lower(coalesce(t,'')),
    '\m(plc|p\.l\.c|ag|se|sa|s\.a|nv|n\.v|inc|corp|corporation|co|company|ltd|limited|spa|s\.p\.a|ab|publ|asa|oyj|a/s|kgaa|gmbh|holding|holdings|group|grupo|the|class|cl|a|b|ser|series|reg|registered|shares|ord|ordinary)\M', ' ', 'g'),
    '[^a-z0-9]+', ' ', 'g'))
$function$;
