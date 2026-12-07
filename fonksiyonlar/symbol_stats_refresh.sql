CREATE OR REPLACE FUNCTION public.symbol_stats_refresh(p_symbol integer)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  insert into symbol_stats(symbol_id, first_date, last_date, n_bars, suspect, warn)
  select p_symbol, min(date), max(date), count(*),
    (select count(*) from dq_flags where symbol_id=p_symbol and severity='şüpheli'),
    (select count(*) from dq_flags where symbol_id=p_symbol and severity='uyarı')
  from daily_bars where symbol_id=p_symbol
  on conflict (symbol_id) do update set first_date=excluded.first_date, last_date=excluded.last_date, n_bars=excluded.n_bars,
    suspect=excluded.suspect, warn=excluded.warn, updated_at=now() $function$;
