CREATE OR REPLACE FUNCTION public.cuph_random_event()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 -- Cup & handle olaylarından rastgele biri (kırılım S&P üyeliği içinde)
 select jsonb_build_object('symbol_id', e.symbol_id, 'start', e.start_d) from cuph_ev e where e.in_sp order by random() limit 1 $function$;
