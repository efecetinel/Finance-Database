CREATE OR REPLACE FUNCTION public.dq_bars(p_symbol integer)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(jsonb_agg(jsonb_build_array(date,open,high,low,close,adj_close,volume*coalesce(vol_factor,1),adj_factor,split_factor) order by date),'[]'::jsonb)
  from daily_bars where symbol_id=p_symbol $function$;
