CREATE OR REPLACE FUNCTION public.bist_mali_duz_hepsi()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; n int := 0;
begin
  for r in select symbol_id from bist_mali_ham where durum='bitti' loop n := n + bist_mali_duz(r.symbol_id); end loop;
  update bist_mali x set para_karisik = k.karisik from (
    select symbol_id, count(distinct para_birimi) filter (where para_birimi is distinct from 'TRL') > 1 karisik from bist_mali group by 1) k
  where k.symbol_id=x.symbol_id;
  return n;
end $function$;
