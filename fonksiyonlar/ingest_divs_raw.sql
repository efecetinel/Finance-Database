CREATE OR REPLACE FUNCTION public.ingest_divs_raw(p_symbol_id bigint, p_rows jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int;
begin
  delete from corp_divs where symbol_id=p_symbol_id;
  insert into corp_divs(symbol_id, date, value, adj_value, currency, pay_date)
  select p_symbol_id, (r->>'date')::date, coalesce((r->>'unadjustedValue')::float8, (r->>'value')::float8), (r->>'value')::float8, r->>'currency',
    case when r->>'paymentDate' ~ '^\d{4}-\d{2}-\d{2}' then (r->>'paymentDate')::date end
  from jsonb_array_elements(p_rows) r where r->>'date' ~ '^\d{4}-\d{2}-\d{2}'
  on conflict (symbol_id, date) do update set value = corp_divs.value + excluded.value, adj_value = corp_divs.adj_value + excluded.adj_value;
  get diagnostics n = row_count;
  insert into data_loads(table_name, source, symbol_id, row_count) values ('corp_divs', 'eodhd', p_symbol_id, n);
  return n;
end $function$;
