CREATE OR REPLACE FUNCTION public.sp_quality()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
drop table if exists sp_q;
create table sp_q as
with m as (select distinct p.symbol_id, b.date, b.close, b.volume, lag(b.close) over (partition by p.symbol_id, p.rid order by b.date) pc, lead(b.close) over (partition by p.symbol_id, p.rid order by b.date) nc
  from sp500_periods p join daily_bars b on b.symbol_id=p.symbol_id and b.date>=greatest(p.date_from,'2000-01-01') and b.date<=coalesce(p.date_to,'2026-12-31')),
r as (select symbol_id, date, close/pc-1 r1, nc/close-1 r2, volume from m)
select symbol_id, count(*) days,
 count(*) filter (where abs(r1)>0.5 and abs(r2)>0.33 and sign(r1)<>sign(r2)) spikes,
 count(*) filter (where coalesce(volume,0)=0) zero_vol
from r group by symbol_id;
return (select count(*) from sp_q);
end $function$;
