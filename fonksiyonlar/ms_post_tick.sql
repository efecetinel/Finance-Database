CREATE OR REPLACE FUNCTION public.ms_post_tick(p_n integer DEFAULT 15)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Mid/small post_load kuyruğu (2026-11-07): her çağrıda p_n hisse; hata olursa kaydedip devam eder
declare r record; k int := 0;
begin
  for r in select symbol_id from ms_post_queue where done_at is null and err is null order by symbol_id limit p_n for update skip locked loop
    begin
      perform post_load(r.symbol_id);
      update ms_post_queue set done_at = now() where symbol_id = r.symbol_id;
    exception when others then
      update ms_post_queue set err = left(sqlerrm, 300) where symbol_id = r.symbol_id;
    end;
    k := k + 1;
  end loop;
  if k = 0 then perform cron.unschedule('ms-post'); end if;
  return k;
end $function$;
