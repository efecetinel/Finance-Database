CREATE OR REPLACE FUNCTION public.corp_events(p_symbol integer)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('date',date,'kind',kind,'ratio',ratio,'in_price',in_price) order by date),'[]'::jsonb)
  from corp_splits where symbol_id=p_symbol $function$;
