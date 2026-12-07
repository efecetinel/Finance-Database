CREATE OR REPLACE FUNCTION public.zero_clean()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
  create table if not exists bars_zero_bak_20261112 as select b.* from daily_bars b where b.close<=0 and b.symbol_id in (select distinct symbol_id from universe_ms2);
  delete from daily_bars b using bars_zero_bak_20261112 z where b.symbol_id=z.symbol_id and b.date=z.date;
  insert into fix_q(symbol_id) select distinct symbol_id from bars_zero_bak_20261112 on conflict (symbol_id) do update set done=false;
  perform cron.unschedule('zero-clean');
end $function$;
