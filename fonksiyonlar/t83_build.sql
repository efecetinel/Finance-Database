CREATE OR REPLACE FUNCTION public.t83_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
drop table if exists t83_we; drop table if exists t83_px; drop table if exists t83_pick; drop table if exists t83w;
create table t83_we as select d, lead(d) over (order by d) nd, lag(d) over (order by d) pd from (select max(date) d from daily_bars where symbol_id=50666 and date between '2003-09-01' and '2026-10-31' group by date_trunc('week',date)) z;
create table t83_px as select b.symbol_id, w.d, b.adj_close a from t83_we w join daily_bars b on b.date=w.d where b.symbol_id in (select symbol_id from sp500_periods);
create index on t83_px(symbol_id, d);
create table t83_pick as
with m as (select w.d, w.pd, w.nd, p.symbol_id from t83_we w join sp500_periods p on w.d>=p.date_from and w.d<=coalesce(p.date_to,'9999-12-31') where w.pd is not null and w.nd is not null),
r as (select m.*, x.a a0, y.a ap, z.a an from m join t83_px x on x.symbol_id=m.symbol_id and x.d=m.d join t83_px y on y.symbol_id=m.symbol_id and y.d=m.pd left join t83_px z on z.symbol_id=m.symbol_id and z.d=m.nd),
r2 as (select d, symbol_id, a0/ap-1 rw, coalesce(an, (select q.adj_close from daily_bars q where q.symbol_id=r.symbol_id and q.date<=r.nd order by q.date desc limit 1))/a0-1 fwd from r)
select d, symbol_id, fwd, percent_rank() over (partition by d order by rw) < 0.10 los from r2;
create table t83w as
with s as (select d, avg(fwd) filter (where los) port, avg(fwd) bench, count(*) filter (where los) nl from t83_pick group by d),
lp as (select d, symbol_id from t83_pick where los),
t as (select w.d, (select count(*) from lp a where a.d=w.d and not exists (select 1 from lp b where b.d=w.pd and b.symbol_id=a.symbol_id)) new_n from t83_we w)
select s.d, s.port, s.bench, s.nl, t.new_n, w.nd from s join t on t.d=s.d join t83_we w on w.d=s.d;
return (select count(*) from t83w);
end $function$;
