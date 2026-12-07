CREATE OR REPLACE FUNCTION public.cuph_label_list()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 select coalesce(jsonb_agg(jsonb_build_object('ord',s.ord,'symbol_id',s.symbol_id,'code',y.code,'start',s.start_d,'end',s.end_d,'label',s.label) order by s.ord),'[]'::jsonb) from cuph_label_sample s join symbols y on y.id=s.symbol_id $function$;
