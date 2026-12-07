CREATE OR REPLACE FUNCTION public.ew_fwd_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
drop table if exists sp_cal; drop table if exists ew_fwd;
create table sp_cal as select date d, row_number() over (order by date) i from daily_bars where symbol_id=50666 and date>='2003-01-01';
create table ew_fwd as
with e as (select distinct entry_d d from t78),
ec as (select e.d, c.i from e join sp_cal c on c.d=e.d),
h as (select ec.d, (select d from sp_cal where i=ec.i+20) d21, (select d from sp_cal where i=ec.i+62) d63, (select d from sp_cal where i=ec.i+125) d126 from ec),
m as (select h.*, p.symbol_id from h join sp500_periods p on h.d>=p.date_from and h.d<=coalesce(p.date_to,'9999-12-31')),
r as (select m.d, b0.adj_close a0,
  (select q.adj_close from daily_bars q where q.symbol_id=m.symbol_id and q.date<=m.d21 order by q.date desc limit 1) a21,
  (select q.adj_close from daily_bars q where q.symbol_id=m.symbol_id and q.date<=m.d63 order by q.date desc limit 1) a63,
  (select q.adj_close from daily_bars q where q.symbol_id=m.symbol_id and q.date<=m.d126 order by q.date desc limit 1) a126, m.d21, m.d63, m.d126
  from m join daily_bars b0 on b0.symbol_id=m.symbol_id and b0.date=m.d)
select d, avg(a21/a0-1) filter (where d21 is not null) b21, avg(a63/a0-1) filter (where d63 is not null) b63, avg(a126/a0-1) filter (where d126 is not null) b126 from r group by d;
return (select count(*) from ew_fwd); end $function$;
