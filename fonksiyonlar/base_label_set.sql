CREATE OR REPLACE FUNCTION public.base_label_set(p_ord integer, p_label text)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 update base_label_sample set label = p_label, labeled_at = now() where ord = p_ord and p_label in ('evet','hayir','emin_degil') $function$;
