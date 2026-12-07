CREATE OR REPLACE FUNCTION public.data_status()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
SELECT jsonb_build_object(
  'symbols', COALESCE((SELECT jsonb_agg(x ORDER BY x->>'market') FROM (
     SELECT jsonb_build_object('market', COALESCE(market, exchange),
       'active', count(*) FILTER (WHERE NOT is_delisted),
       'delisted', count(*) FILTER (WHERE is_delisted)) x
     FROM symbols GROUP BY COALESCE(market, exchange)) s), '[]'::jsonb),
  'bars', COALESCE((SELECT jsonb_agg(x) FROM (
     SELECT jsonb_build_object('table', d.table_name, 'market', COALESCE(s.market, s.exchange, '—'),
       'symbols', count(DISTINCT d.symbol_id), 'first', min(d.date_from), 'last', max(d.date_to),
       'rows', COALESCE(sum(d.row_count),0)) x
     FROM data_loads d LEFT JOIN symbols s ON s.id = d.symbol_id
     WHERE d.table_name IN ('daily_bars','minute_bars')
     GROUP BY d.table_name, COALESCE(s.market, s.exchange, '—')
     ORDER BY d.table_name, 1) b), '[]'::jsonb),
  'events', COALESCE((SELECT jsonb_agg(x) FROM (
     SELECT jsonb_build_object('type', event_type, 'count', count(*), 'first', min(event_date), 'last', max(event_date)) x
     FROM events GROUP BY event_type ORDER BY event_type) e), '[]'::jsonb),
  'macro', COALESCE((SELECT jsonb_agg(x) FROM (
     SELECT jsonb_build_object('code', c.code, 'name', i.name, 'first', c.f, 'last', c.l) x
     FROM (SELECT series_code code, min(date) f, max(date) l FROM macro_series GROUP BY series_code
           UNION SELECT series_code, NULL, NULL FROM macro_series_info
           WHERE series_code NOT IN (SELECT DISTINCT series_code FROM macro_series)) c
     LEFT JOIN macro_series_info i ON i.series_code = c.code ORDER BY c.code) m), '[]'::jsonb)
);
$function$;
