CREATE OR REPLACE FUNCTION public.tr_bedelsiz_kap_al(p_token text, p_rows jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin raise exception 'kapali: tek kullanimlik tasima fonksiyonu (2026-12-23)'; end $function$;
