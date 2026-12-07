CREATE OR REPLACE FUNCTION public.split_sweep()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record;
begin
  for r in select distinct s.symbol_id from corp_splits s where s.kind='split' and not s.in_price and s.symbol_id in (select symbol_id from universe_ms2) loop
    perform adj_compute(r.symbol_id);
  end loop;
  perform cron.unschedule('split-sweep');
end $function$;
