CREATE OR REPLACE FUNCTION public.post_batch(p_batch integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; n int := 0;
begin
  for r in select symbol_id from load_batches where batch=p_batch and processed_at is null loop
    perform post_load(r.symbol_id); n := n + 1;
  end loop;
  return n;
end $function$;
