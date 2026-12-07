CREATE OR REPLACE FUNCTION public.cons_random_event(p_dd double precision DEFAULT '-0.30'::numeric)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Yatay bant testindeki (test 75/78) olaylardan rastgele bir Faz I bandı: bant başından önceki haftanın fazı IV veya I (düşüş sonrası)
  select jsonb_build_object('symbol_id', symbol_id, 'start', start_d, 'fz', fz) from cons_e2 where fz in ('IV','I') order by random() limit 1
$function$;
