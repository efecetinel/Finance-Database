CREATE OR REPLACE FUNCTION public.base_list()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 -- Faz I tabanları (başlangıcı S&P üyeliği içinde), yeniden eskiye; Efe'nin işaretiyle
 select coalesce(jsonb_agg(jsonb_build_object('symbol_id',e.symbol_id,'code',y.code,'start',e.start_d,'end',e.end_d,'a',e.kat,'dir',e.dir,'label',l.label,'note',l.note) order by e.start_d desc),'[]'::jsonb)
 from base_ev e join symbols y on y.id=e.symbol_id left join catalog_label l on l.code='AR_FAZ1' and l.symbol_id=e.symbol_id and l.start_d=e.start_d
 where exists (select 1 from sp500_periods p where p.symbol_id=e.symbol_id and e.start_d between p.date_from and coalesce(p.date_to,'2099-01-01')) $function$;
