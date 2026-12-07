CREATE OR REPLACE FUNCTION public.phase_list(p_phase text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 -- Katalog: bir fazın dönemleri (S&P üyeliği içinde başlayan), yeniden eskiye (2026-11-11)
 select coalesce(jsonb_agg(jsonb_build_object('symbol_id',e.symbol_id,'code',y.code,'start',e.start_d,'end',e.end_d,'weeks',e.weeks,'open',e.last_seg) order by e.start_d desc, y.code),'[]'::jsonb)
 from cat_phase_ev e join symbols y on y.id=e.symbol_id where e.phase=p_phase $function$;
