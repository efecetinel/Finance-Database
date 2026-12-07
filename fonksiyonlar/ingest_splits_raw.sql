CREATE OR REPLACE FUNCTION public.ingest_splits_raw(p_symbol_id bigint, p_rows jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int;
begin
  delete from corp_splits where symbol_id=p_symbol_id;
  insert into corp_splits(symbol_id, date, ratio, factor, kind)
  select p_symbol_id, (r->>'date')::date, r->>'split',
    split_part(r->>'split','/',1)::float8 / nullif(split_part(r->>'split','/',2)::float8,0), split_kind(r->>'split')
  from jsonb_array_elements(p_rows) r where r->>'date' ~ '^\d{4}-\d{2}-\d{2}' and r->>'split' like '%/%'
  on conflict do nothing;
  get diagnostics n = row_count;
  perform corp_split_fix_apply(p_symbol_id); -- elle düzeltmeler (corp_split_fix) EODHD verisinin üstüne
  insert into data_loads(table_name, source, symbol_id, row_count) values ('corp_splits', 'eodhd', p_symbol_id, n);
  return n;
end $function$;
