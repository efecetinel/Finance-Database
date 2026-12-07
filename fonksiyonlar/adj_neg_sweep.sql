CREATE OR REPLACE FUNCTION public.adj_neg_sweep()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record;
begin
  for r in select distinct symbol_id from daily_bars where adj_factor<=0 loop perform adj_compute(r.symbol_id); end loop;
  perform cron.unschedule('adj-neg');
end $function$;
