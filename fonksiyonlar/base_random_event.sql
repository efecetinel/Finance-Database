CREATE OR REPLACE FUNCTION public.base_random_event()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Faz I tabanlarından rastgele biri (S&P üyeliği içinde başlayan)
  select jsonb_build_object('symbol_id', e.symbol_id, 'start', e.start_d) from base_ev e where e.start_d is not null
   and exists (select 1 from sp500_periods p where p.symbol_id=e.symbol_id and e.start_d between p.date_from and coalesce(p.date_to,'2099-01-01')) order by random() limit 1
$function$;
