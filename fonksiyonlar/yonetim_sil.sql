CREATE OR REPLACE FUNCTION public.yonetim_sil(p_tablo regclass, p_kosul text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  n int;
  k text := lower(regexp_replace(coalesce(p_kosul, ''), '[\s();]+', '', 'g'));
begin
  if k = '' or k in ('true', '1=1') then
    raise exception 'yonetim_sil: koşul zorunlu (boş, true veya 1=1 olamaz)';
  end if;
  execute format('delete from %s where %s', p_tablo, p_kosul);
  get diagnostics n = row_count;
  return n;
end
$function$;
