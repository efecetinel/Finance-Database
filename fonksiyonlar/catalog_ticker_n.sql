CREATE OR REPLACE FUNCTION public.catalog_ticker_n(p_source text, p_filter jsonb DEFAULT NULL::jsonb)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
select case
  when p_source = 'sharp_series' and p_filter->>'only' = 'spy' then
    (select count(*)::int from symbols s where s.code = 'SPY' and s.exchange = 'US' and exists (select 1 from daily_bars b where b.symbol_id = s.id))
  when p_source = 'news19_series' then (select count(distinct symbol_id)::int from news_events where ntype_final is not null and date between '2019-01-01' and '2019-12-31')
  when p_source = 'prod_series' then (select count(distinct symbol_id)::int from av19_cand where keep)
  when p_source = 'gap_series' then (select count(distinct symbol_id)::int from gap_reason)
  when p_source in ('phase_series','cons_series','base_series','sharp_series','atrx_series','cuph_series') then
    (select count(distinct p.symbol_id)::int from sp500_periods p join symbol_stats t on t.symbol_id = p.symbol_id where t.n_bars > 0)
  when p_source = 'intraday_events' then (select count(distinct symbol_id)::int from minute_bars)
  when p_source = 'catalog_events' then (select count(distinct coalesce(e.symbol_id::text, 'pk:'||(e.extra->>'_pk')))::int from catalog_events e join catalog_setups s on s.id = e.setup_id where s.source = 'catalog_events' and s.active and s.src_filter = p_filter)
  else 0 end $function$;
