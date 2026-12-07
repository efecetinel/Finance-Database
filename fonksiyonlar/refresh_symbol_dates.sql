CREATE OR REPLACE FUNCTION public.refresh_symbol_dates(p_ids bigint[])
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  update symbols s set first_date = x.f, last_date = x.l
  from (select symbol_id, min(date) f, max(date) l from daily_bars where symbol_id = any(p_ids) group by 1) x
  where s.id = x.symbol_id;
$function$;
