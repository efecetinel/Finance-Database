CREATE OR REPLACE FUNCTION public.ingest_symbols_raw(p_exchange text, p_active jsonb, p_delisted jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into eodhd_list_blob(exchange, active, delisted) values (p_exchange, p_active, p_delisted);
  return 1;
end $function$;
