CREATE OR REPLACE FUNCTION public.catalog_bench_px(bid bigint, d date)
 RETURNS double precision
 LANGUAGE sql
 STABLE
AS $function$
 select adj_close from daily_bars where symbol_id=bid and date<=d order by date desc limit 1 $function$;
