CREATE OR REPLACE FUNCTION public.exclude_symbol(p_symbol bigint, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  delete from daily_bars where symbol_id=p_symbol;
  delete from corp_divs where symbol_id=p_symbol;
  delete from corp_splits where symbol_id=p_symbol;
  delete from dq_flags where symbol_id=p_symbol;
  delete from symbol_stats where symbol_id=p_symbol;
  delete from sp500_periods where symbol_id=p_symbol;
  delete from load_batches where symbol_id=p_symbol;
  update symbols set extra = coalesce(extra,'{}'::jsonb) || jsonb_build_object('dislandi', p_reason || ' (' || current_date || ')') where id=p_symbol;
end $function$;
