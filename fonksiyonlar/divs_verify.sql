CREATE OR REPLACE FUNCTION public.divs_verify(p_symbol bigint)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- Yalnız büyük (önceki kapanışın %10'undan fazla) ve split/spin-off ile aynı güne denk gelen temettü çift kayıt sayılır
  update corp_divs v set ignored = exists (select 1 from corp_splits s where s.symbol_id=v.symbol_id and s.in_price and abs(s.date - v.date) <= 1)
    and v.value > 0.10 * coalesce((select close from daily_bars where symbol_id=v.symbol_id and date < v.date order by date desc limit 1), 1e12)
  where v.symbol_id=p_symbol $function$;
