CREATE OR REPLACE FUNCTION public.t65_year(y integer)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
create temp table if not exists _b(symbol_id int, date date, close numeric, volume numeric, rn int) on commit drop;
truncate _b;
create temp table if not exists _ev on commit drop as select * from q_ev limit 0;
truncate _ev;
insert into _ev select q.* from q_ev q join us_universe u on u.symbol_id=q.symbol_id and u.dahil and u.sinif like 'ABD şirketi%'
  join us_liq_year l on l.symbol_id=q.symbol_id and l.yr=y and l.traded>=0.5*l.days and l.med_nom>=1e6
  where q.d >= make_date(y,1,1) and q.d < make_date(y+1,1,1) and q.d <= '2026-07-31';
insert into _b select b.symbol_id, b.date, b.close, b.volume, row_number() over (partition by b.symbol_id order by b.date)
  from daily_bars b where b.symbol_id in (select symbol_id from _ev) and b.date between make_date(y,1,1)-10 and make_date(y+1,1,1)+100;
create index on _b(symbol_id, rn); create index on _b(symbol_id, date); analyze _b;
insert into t65_res
with g as (select date, close from daily_bars where symbol_id=50659 and date between make_date(y,1,1)-10 and make_date(y+1,1,1)+100),
lastb as (select symbol_id, max(rn) mrn, max(date) md from _b group by 1),
e3 as (select ev.symbol_id, ev.d, ev.t, ev.est, ev.act,
  case when ev.t='seans öncesi' then f0.rn when ev.t='kapanış sonrası' then f1.rn
   else case when coalesce(f0.volume,0)>=coalesce(f1.volume,0) then f0.rn else f1.rn end end rrn
  from _ev ev
  left join lateral (select rn, volume from _b where _b.symbol_id=ev.symbol_id and _b.date>=ev.d order by date limit 1) f0 on true
  left join lateral (select rn, volume from _b where _b.symbol_id=ev.symbol_id and _b.date>ev.d order by date limit 1) f1 on true),
e4 as (select e3.*, r.date rd, r.close c1, p.close c0, lb.mrn - e3.rrn left_n, lb.md,
  x5.close c5, x5.date d5, x20.close c20, x20.date d20, x60.close c60, x60.date d60
  from e3 join lastb lb on lb.symbol_id=e3.symbol_id
  join _b r on r.symbol_id=e3.symbol_id and r.rn=e3.rrn join _b p on p.symbol_id=e3.symbol_id and p.rn=e3.rrn-1
  join _b x5 on x5.symbol_id=e3.symbol_id and x5.rn=least(e3.rrn+5, lb.mrn)
  join _b x20 on x20.symbol_id=e3.symbol_id and x20.rn=least(e3.rrn+20, lb.mrn)
  join _b x60 on x60.symbol_id=e3.symbol_id and x60.rn=least(e3.rrn+60, lb.mrn))
select symbol_id, d, t, rd,
 c1/c0 - (select g1.close from g g1 where g1.date<=rd order by g1.date desc limit 1)/(select g0.close from g g0 where g0.date<rd order by g0.date desc limit 1),
 case when left_n>=5 or md < '2026-10-01' then c5/c1 - (select close from g where date<=d5 order by date desc limit 1)/(select close from g where date<=rd order by date desc limit 1) end,
 case when left_n>=20 or md < '2026-10-01' then c20/c1 - (select close from g where date<=d20 order by date desc limit 1)/(select close from g where date<=rd order by date desc limit 1) end,
 case when left_n>=60 or md < '2026-10-01' then c60/c1 - (select close from g where date<=d60 order by date desc limit 1)/(select close from g where date<=rd order by date desc limit 1) end,
 est, act, c0
from e4 where c0>=5 and c1>0;
drop table _b; drop table _ev;
end $function$;
