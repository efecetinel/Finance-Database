CREATE OR REPLACE FUNCTION public.cons_build()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  drop table if exists cons_d;
  create table cons_d as
  select b.symbol_id, row_number() over (partition by b.symbol_id order by b.date)::int i, b.date, b.close*coalesce(b.adj_factor,1) ac
  from daily_bars b where b.symbol_id in (select distinct symbol_id from sp500_periods where symbol_id is not null) and b.date >= '2002-06-01' and b.close > 0;
  alter table cons_d add column mx float8, add column mn float8, add column mem bool;
  update cons_d d set mx = w.mx, mn = w.mn from (select symbol_id, i, case when count(*) over k = 60 then max(ac) over k end mx, min(ac) over k mn from cons_d window k as (partition by symbol_id order by i rows between 59 preceding and current row)) w where w.symbol_id=d.symbol_id and w.i=d.i;
  update cons_d d set mem = exists (select 1 from sp500_periods p where p.symbol_id=d.symbol_id and d.date between p.date_from and coalesce(p.date_to,'2099-01-01'));
  create index on cons_d(symbol_id, i);
  analyze cons_d;
  insert into runner_settings(key,value) values ('cons_done', now()::text) on conflict (key) do update set value=excluded.value;
end $function$;
