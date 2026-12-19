CREATE OR REPLACE FUNCTION public.eu_split_duzelt_calis()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; n int:=0; begin
 for r in select distinct symbol_id from eu_yer_tutucu_sil loop perform adj_compute(r.symbol_id); n:=n+1; end loop;
 return n; end $function$;
