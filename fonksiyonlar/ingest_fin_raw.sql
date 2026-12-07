CREATE OR REPLACE FUNCTION public.ingest_fin_raw(p_symbol_id bigint, p_data jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Tam temel veri: bilanço/EPS (ingest_fin_core) + hisse adedi geçmişi ve sektör (ingest_fund_raw) + tür/ülke (mid/small seçimi için). Tek EODHD çağrısı (10 kredi).
declare n int; g jsonb := coalesce(p_data->'General','{}'::jsonb);
begin
  n := ingest_fin_core(p_symbol_id, p_data);
  perform ingest_fund_raw(p_symbol_id, p_data);
  update fund_snapshot set sec_type = g->>'Type', country_iso = g->>'CountryISO', home_category = g->>'HomeCategory', ipo_date = nullif(g->>'IPODate','')::date where symbol_id = p_symbol_id;
  return n;
end $function$;
