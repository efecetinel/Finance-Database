CREATE OR REPLACE FUNCTION public.pe_p(v double precision, d integer DEFAULT 1)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
 select case when v is null then '' when round(v::numeric,d)<0 then '−%'||replace(to_char(abs(round(v::numeric,d)), case when d=1 then 'FM9990.0' else 'FM9990.00' end),'.',',')
 else '%'||replace(to_char(round(v::numeric,d), case when d=1 then 'FM9990.0' else 'FM9990.00' end),'.',',') end $function$;
