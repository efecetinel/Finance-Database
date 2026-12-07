CREATE OR REPLACE FUNCTION public.us_breadth_step(p_n integer DEFAULT 150)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare ids bigint[]; begin
  select array_agg(symbol_id) into ids from (select symbol_id from us_breadth_todo where not done order by symbol_id limit p_n for update skip locked) x;
  if ids is null then return 0; end if;
  insert into us_breadth(date, n, above200, hi52, lo52)
  select date, count(*), count(*) filter (where adj_close > ma200), count(*) filter (where adj_close >= hi), count(*) filter (where adj_close <= lo)
  from (
    select date, adj_close, close, volume,
      avg(adj_close) over w200 ma200, max(adj_close) over w252 hi, min(adj_close) over w252 lo,
      count(*) over w252 c
    from daily_bars where symbol_id = any(ids) and date >= '1989-01-01' and adj_close > 0
    window w200 as (partition by symbol_id order by date rows 199 preceding),
           w252 as (partition by symbol_id order by date rows 251 preceding)
  ) t where date >= '1990-01-01' and c = 252 and close >= 1 and volume > 0
  group by date
  on conflict (date) do update set n = us_breadth.n + excluded.n, above200 = us_breadth.above200 + excluded.above200,
    hi52 = us_breadth.hi52 + excluded.hi52, lo52 = us_breadth.lo52 + excluded.lo52;
  update us_breadth_todo set done = true where symbol_id = any(ids);
  return array_length(ids,1);
end $function$;
