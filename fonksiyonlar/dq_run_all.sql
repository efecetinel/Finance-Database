CREATE OR REPLACE FUNCTION public.dq_run_all(p_symbol integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int; begin n := dq_run(p_symbol); perform symbol_stats_refresh(p_symbol); return n; end $function$;
