CREATE OR REPLACE FUNCTION public.tlp(v double precision)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
 select case when v is null then '—' else (case when v<0 then '−' else '' end)||'%'||replace(to_char(abs(v)*100,'FM990.0'),'.',',') end $function$;
