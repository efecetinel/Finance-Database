CREATE OR REPLACE FUNCTION public.post_batch(p_batch integer, p_limit integer DEFAULT 100000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; n int := 0;
begin
  for r in select symbol_id from load_batches where batch=p_batch and processed_at is null order by symbol_id limit p_limit loop
    perform post_load(r.symbol_id); n := n + 1;
  end loop;
  return n;
end $function$;
