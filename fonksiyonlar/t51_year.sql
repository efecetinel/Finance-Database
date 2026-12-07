CREATE OR REPLACE FUNCTION public.t51_year(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare rc int;
begin
insert into t51_m
with sy as (
  select l.symbol_id from us_liq_year l join us_universe u on u.symbol_id=l.symbol_id and u.dahil
  where l.yr=y and l.traded>=0.5*l.days and l.med_nom>=100000
  and l.symbol_id not in (select drop_id from us_dup_pairs where keep and drop_id is not null)),
b as (select d.symbol_id, d.date, d.adj_close a, d.close c from daily_bars d join sy using(symbol_id)
  where d.date between make_date(y-1,1,1) and make_date(y+1,2,15) and d.adj_close>0),
r as (select *, ln(a/lag(a) over(partition by symbol_id order by date)) lr,
  (lead(date) over(partition by symbol_id order by date) is null or date_trunc('month',lead(date) over(partition by symbol_id order by date))<>date_trunc('month',date)) ism from b),
v as (select symbol_id,date,a,c, stddev(lr) over w sd, count(lr) over w nobs, ism from r window w as (partition by symbol_id order by date rows 251 preceding)),
m as (select symbol_id,date,a,c,sd,nobs, lead(a) over(partition by symbol_id order by date) a_next, lead(date) over(partition by symbol_id order by date) d_next from v where ism)
select symbol_id, date, c, sd, case when d_next < (date_trunc('month',date)+interval '2 month')::date then ln(a_next/a) end
from m where extract(year from date)=y and nobs>=200 and date < date_trunc('month', now())::date - 1;
get diagnostics rc=row_count; return rc; end $function$;
