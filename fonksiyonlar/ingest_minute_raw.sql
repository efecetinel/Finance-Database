CREATE OR REPLACE FUNCTION public.ingest_minute_raw(p_symbol_id bigint, p_rows jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int; f timestamptz; l timestamptz;
begin
  insert into minute_bars(symbol_id, ts, open, high, low, close, volume)
  select p_symbol_id, to_timestamp((r->>'timestamp')::bigint), (r->>'open')::real, (r->>'high')::real,
         (r->>'low')::real, (r->>'close')::real, round(coalesce((r->>'volume')::numeric,0))::bigint
  from jsonb_array_elements(p_rows) r
  where jsonb_typeof(r) = 'object' and r->>'timestamp' ~ '^\d+$'
  on conflict (symbol_id, ts) do update set open=excluded.open, high=excluded.high, low=excluded.low,
    close=excluded.close, volume=excluded.volume;
  get diagnostics n = row_count;
  select min(to_timestamp((r->>'timestamp')::bigint)), max(to_timestamp((r->>'timestamp')::bigint)) into f, l
  from jsonb_array_elements(p_rows) r where jsonb_typeof(r) = 'object' and r->>'timestamp' ~ '^\d+$';
  insert into data_loads(table_name, source, symbol_id, row_count, date_from, date_to)
  values ('minute_bars', 'eodhd', p_symbol_id, n, f::date, l::date);
  return n;
end $function$;
