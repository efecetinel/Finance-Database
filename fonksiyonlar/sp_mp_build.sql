CREATE OR REPLACE FUNCTION public.sp_mp_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
drop table if exists sp_me; drop table if exists sp_mpx; drop table if exists sp_mp;
create table sp_me as select d, row_number() over (order by d) i from (select max(date) d from daily_bars where symbol_id=50666 and date between '2002-01-01' and '2026-10-31' group by date_trunc('month',date)) z;
create table sp_mpx as select b.symbol_id, m.i, m.d, b.adj_close a from sp_me m join daily_bars b on b.date=m.d where b.symbol_id in (select symbol_id from sp500_periods);
create index on sp_mpx(symbol_id, i);
create table sp_mp as
with mem as (select m.d, m.i, p.symbol_id from sp_me m join sp500_periods p on m.d>=p.date_from and m.d<=coalesce(p.date_to,'9999-12-31'))
select mem.d, mem.i, mem.symbol_id, x0.a a0,
 x1.a/x12.a-1 r121, x0.a/x1.a-1 r1,
 coalesce(xn.a, (select q.adj_close from daily_bars q where q.symbol_id=mem.symbol_id and q.date<=(select d from sp_me where i=mem.i+1) order by q.date desc limit 1))/x0.a-1 fwd
from mem join sp_mpx x0 on x0.symbol_id=mem.symbol_id and x0.i=mem.i
left join sp_mpx x1 on x1.symbol_id=mem.symbol_id and x1.i=mem.i-1
left join sp_mpx x12 on x12.symbol_id=mem.symbol_id and x12.i=mem.i-12
left join sp_mpx xn on xn.symbol_id=mem.symbol_id and xn.i=mem.i+1
where mem.i < (select max(i) from sp_me);
return (select count(*) from sp_mp);
end $function$;
