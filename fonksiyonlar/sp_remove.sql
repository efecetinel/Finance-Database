CREATE OR REPLACE FUNCTION public.sp_remove()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare ids bigint[]; begin
select array_agg(symbol_id) into ids from sp_removed_20261112;
delete from sp500_periods where symbol_id = any(ids);
delete from samples where symbol_id = any(ids);
delete from fin_q where symbol_id = any(ids);
delete from eps_hist where symbol_id = any(ids);
delete from corp_split_fix where symbol_id = any(ids);
delete from cik_lu where symbol_id = any(ids);
delete from symbols where id = any(ids);
return array_length(ids,1); end $function$;
