CREATE OR REPLACE FUNCTION public.sec_clean(h text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
 select btrim(regexp_replace(replace(replace(replace(replace(replace(replace(replace(regexp_replace(regexp_replace(h,'<(script|style)[^>]*>.*?</\1>','','gis'),'<[^>]+>',' ','g'),'&#160;',' '),'&nbsp;',' '),'&#8217;',''''),'&#8220;','"'),'&#8221;','"'),'&amp;','&'),'&#8212;','—'),'\s+',' ','g'))
$function$;
