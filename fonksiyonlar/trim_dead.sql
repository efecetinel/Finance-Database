CREATE OR REPLACE FUNCTION public.trim_dead(p_symbol bigint)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare sp_from date; sp_to date; n1 int := 0; n2 int := 0; med float8;
begin
  select min(date_from), max(coalesce(date_to,'2999-01-01')) into sp_from, sp_to from sp500_periods where symbol_id=p_symbol;
  if sp_from is null then return 0; end if;
  -- üyelik sırasındaki medyan hacmin %1'inden az hacim de "ölü" sayılır
  select percentile_cont(0.5) within group (order by d.volume) into med from daily_bars d
    join sp500_periods p on p.symbol_id=d.symbol_id and d.date between p.date_from and coalesce(p.date_to,'2999-01-01') where d.symbol_id=p_symbol;
  med := coalesce(med, 0);
  with w as (select date,
      avg(case when coalesce(volume,0)=0 or high=low then 1 else 0 end) over (order by date rows between current row and 59 following) dead_f,
      avg(case when coalesce(volume,0)=0 or high=low then 1 else 0 end) over (order by date rows between 59 preceding and current row) dead_b
    from daily_bars where symbol_id=p_symbol),
  x as (select date,
      min(case when dead_f > 0.5 then 1 else 0 end) over (order by date desc rows between unbounded preceding and current row) tail,
      min(case when dead_b > 0.5 then 1 else 0 end) over (order by date rows between unbounded preceding and current row) head
    from w),
  del as (delete from daily_bars d using x where d.symbol_id=p_symbol and d.date=x.date
          and ((x.tail=1 and x.date > sp_to) or (x.head=1 and x.date < sp_from)) returning 1)
  select count(*) into n1 from del;
  -- Üyelik bittikten sonra ≥180 günlük veri boşluğu varsa boşluktan sonrası başka menkul sayılır
  with g as (select date, date - lag(date) over (order by date) gap from daily_bars where symbol_id=p_symbol),
  cut as (select min(date) d from g where gap >= 180 and date > sp_to),
  del2 as (delete from daily_bars where symbol_id=p_symbol and date >= (select d from cut) returning 1)
  select count(*) into n2 from del2;
  n1 := n1 + n2;
  if n1 > 0 then
    insert into data_loads(table_name, source, symbol_id, row_count) values ('daily_bars', 'trim_dead: üyelik dışı çöp baş/kuyruk silindi', p_symbol, -n1);
  end if;
  return n1;
end $function$;
