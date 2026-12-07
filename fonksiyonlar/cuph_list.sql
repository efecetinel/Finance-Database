CREATE OR REPLACE FUNCTION public.cuph_list()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 select coalesce(jsonb_agg(jsonb_build_object('symbol_id',e.symbol_id,'code',y.code,'start',e.start_d,'end',e.break_d,'a',e.dep,'b',e.hdep,'label',l.label,'note',l.note) order by e.break_d desc),'[]'::jsonb)
 from cuph_ev e join symbols y on y.id=e.symbol_id left join catalog_label l on l.code='AR_CUPH' and l.symbol_id=e.symbol_id and l.start_d=e.start_d where e.in_sp $function$;
