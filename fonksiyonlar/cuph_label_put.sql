CREATE OR REPLACE FUNCTION public.cuph_label_put(p_symbol bigint, p_start date, p_label text)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 insert into cuph_label (symbol_id, start_d, label) values (p_symbol, p_start, p_label)
 on conflict (symbol_id, start_d) do update set label = excluded.label, labeled_at = now() $function$;
