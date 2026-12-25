CREATE OR REPLACE FUNCTION public.tr_mali_al(p_token text, p_tablo text, p_rows jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin raise exception 'kapali: tek kullanimlik tasima fonksiyonu (2026-12-25)'; end $function$;
