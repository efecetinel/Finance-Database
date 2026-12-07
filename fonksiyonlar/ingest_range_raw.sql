CREATE OR REPLACE FUNCTION public.ingest_range_raw(p_symbol_id integer, p_rows jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into symbol_range(symbol_id, first_date, last_date, n_bars)
  select p_symbol_id, min((r->>'date')::date), max((r->>'date')::date), count(*) from jsonb_array_elements(p_rows) r
  on conflict (symbol_id) do update set first_date=excluded.first_date, last_date=excluded.last_date, n_bars=excluded.n_bars, checked_at=now();
  -- Aylık kapanış ve hacim (2003 sonrası): nominal hacim = düzeltilmiş kapanış × (split düzeltilmiş) hacim
  insert into monthly_nv(symbol_id, m, close, adj_close, volume, nv)
  select p_symbol_id, date_trunc('month',(r->>'date')::date)::date, f8(r->>'close'), f8(r->>'adjusted_close'), f8(r->>'volume'),
         f8(r->>'adjusted_close') * f8(r->>'volume')
  from jsonb_array_elements(p_rows) r where (r->>'date') >= '2003-01-01'
  on conflict (symbol_id, m) do update set close=excluded.close, adj_close=excluded.adj_close, volume=excluded.volume, nv=excluded.nv;
  return 1;
end $function$;
