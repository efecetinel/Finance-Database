CREATE OR REPLACE FUNCTION public.t53_year(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare rc int;
begin
insert into t53_max
with sy as (select distinct symbol_id from t51_m where me between make_date(y,1,1) and make_date(y,12,31)),
b as (select d.symbol_id, d.date, d.adj_close a from daily_bars d join sy using(symbol_id)
  where d.date between make_date(y-1,12,15) and make_date(y,12,31) and d.adj_close>0),
r as (select symbol_id, date, a/lag(a) over(partition by symbol_id order by date)-1 rr from b)
select symbol_id, date_trunc('month',date)::date, max(rr), count(rr) from r where date>=make_date(y,1,1) and rr is not null group by 1,2;
get diagnostics rc=row_count; return rc; end $function$;
