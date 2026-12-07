CREATE OR REPLACE FUNCTION public.post_load(p_symbol bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform trim_dead(p_symbol);
  perform adj_compute(p_symbol);
  perform spin_split_auto(p_symbol);
  perform dq_run_all(p_symbol::int);
  update load_batches set processed_at=now() where symbol_id=p_symbol;
end $function$;
