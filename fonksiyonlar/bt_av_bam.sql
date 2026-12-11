CREATE OR REPLACE FUNCTION public.bt_av_bam(t text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$ select case when t ilike 'pre%' then 'BeforeMarket' when t ilike 'post%' then 'AfterMarket' end $function$;
