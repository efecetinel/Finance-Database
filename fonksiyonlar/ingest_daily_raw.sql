CREATE OR REPLACE FUNCTION public.ingest_daily_raw(p_symbol_id bigint, p_rows jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int; f date; l date;
begin
  insert into daily_bars(symbol_id, date, open, high, low, close, adj_close, volume)
  select p_symbol_id, (r->>'date')::date, (r->>'open')::float8, (r->>'high')::float8, (r->>'low')::float8,
         (r->>'close')::float8, (r->>'adjusted_close')::float8, round((r->>'volume')::numeric)::bigint
  from jsonb_array_elements(p_rows) r
  where jsonb_typeof(r) = 'object' and r->>'date' ~ '^\d{4}-\d{2}-\d{2}' and (r->>'date')::date <= last_closed_day()
  on conflict (symbol_id, date) do update set open=excluded.open, high=excluded.high, low=excluded.low,
    close=excluded.close, adj_close=excluded.adj_close, volume=excluded.volume;
  get diagnostics n = row_count;
  select min(date), max(date) into f, l from daily_bars where symbol_id = p_symbol_id;
  update symbols set first_date = f, last_date = l where id = p_symbol_id;
  insert into data_loads(table_name, source, symbol_id, row_count, date_from, date_to) values ('daily_bars', 'eodhd', p_symbol_id, n, f, l);
  return n;
end $function$;
