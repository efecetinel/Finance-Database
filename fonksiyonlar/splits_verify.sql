CREATE OR REPLACE FUNCTION public.splits_verify(p_symbol bigint)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  update corp_splits s set
    in_price = coalesce((
      select abs(ln(p.close / c.close) - ln(s.factor)) <= abs(ln(p.close / c.close))
      from (select close from daily_bars where symbol_id=s.symbol_id and date < s.date and close > 0 order by date desc limit 1) p,
           (select close from daily_bars where symbol_id=s.symbol_id and date >= s.date and close > 0 order by date limit 1) c), false),
    -- hacim: split sonrası/öncesi 60 günlük medyan oranı split oranına 1'den daha yakınsa EODHD hacmi bu split için ham
    vol_raw = coalesce((
      select abs(ln(a.m / b.m) - ln(s.factor)) < abs(ln(a.m / b.m))
      from (select percentile_cont(0.5) within group (order by volume) m from (select volume from daily_bars where symbol_id=s.symbol_id and date < s.date and volume > 0 order by date desc limit 60) x) b,
           (select percentile_cont(0.5) within group (order by volume) m from (select volume from daily_bars where symbol_id=s.symbol_id and date >= s.date and volume > 0 order by date limit 60) x) a
      where a.m > 0 and b.m > 0), false)
  where s.symbol_id=p_symbol and s.factor > 0 $function$;
