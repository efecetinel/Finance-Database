CREATE OR REPLACE FUNCTION public.us_liq_step(p_n integer DEFAULT 100)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare ids bigint[]; begin
  select array_agg(symbol_id) into ids from (select symbol_id from us_liq_todo where not done order by symbol_id limit p_n for update skip locked) x;
  if ids is null then return 0; end if;
  insert into us_liq_year(symbol_id, yr, days, traded, med_nom)
  select symbol_id, extract(year from date)::int, count(*), count(*) filter (where volume>0),
    percentile_cont(0.5) within group (order by close::float8*volume::float8)
  from daily_bars where symbol_id = any(ids) and date >= '1989-01-01' group by 1,2
  on conflict do nothing;
  update us_liq_todo set done=true where symbol_id = any(ids);
  return array_length(ids,1);
end $function$;
