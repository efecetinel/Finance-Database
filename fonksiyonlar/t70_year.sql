CREATE OR REPLACE FUNCTION public.t70_year(y integer)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
create temp table _s on commit drop as
 select distinct n.symbol_id, n.cik from n_sym n join us_universe u on u.symbol_id=n.symbol_id and u.dahil and u.sinif like 'ABD şirketi%'
 join us_liq_year l on l.symbol_id=n.symbol_id and l.yr=y and l.traded>=0.5*l.days and l.med_nom>=1e6
 where exists (select 1 from sec_8k k where k.cik=n.cik and k.accept_ts>=make_date(y,1,1) and k.accept_ts<make_date(y+1,1,1));
create temp table _b on commit drop as
 select b.symbol_id, b.date, b.close, b.volume, row_number() over w rn, lag(b.close) over w pc, lag(b.date) over w pd,
  avg(b.volume) over (partition by b.symbol_id order by b.date rows between 20 preceding and 1 preceding) av
 from daily_bars b where b.symbol_id in (select symbol_id from _s) and b.date between make_date(y,1,1)-45 and make_date(y+1,1,1)+100
 window w as (partition by b.symbol_id order by b.date);
create index on _b(symbol_id,rn); analyze _b;
create temp table _g on commit drop as select date, close, close/lag(close) over (order by date)-1 gr from daily_bars where symbol_id=50659 and date between make_date(y,1,1)-45 and make_date(y+1,1,1)+100;
create index on _g(date);
insert into t70_res
with m as (select b.*, b.close/b.pc-1-g.gr r, b.volume/nullif(b.av,0) vr from _b b join _g g on g.date=b.date
  where b.date>=make_date(y,1,1) and b.date<make_date(y+1,1,1) and b.date<='2026-07-31' and b.pc>=5 and abs(b.close/b.pc-1-g.gr)>=0.08 and b.volume>=2*b.av
  and not exists (select 1 from q_ev e where e.symbol_id=b.symbol_id and e.d between b.date-1 and b.date+3)),
lb as (select symbol_id, max(rn) mrn, max(date) md from _b group by 1)
select m.symbol_id, m.date, m.r, m.vr, kk.items is not null, kk.items,
 case when lb.mrn-m.rn>=5 or lb.md<'2026-10-01' then x5.close/m.close - (select close from _g where date<=x5.date order by date desc limit 1)/(select close from _g where date=m.date) end,
 case when lb.mrn-m.rn>=20 or lb.md<'2026-10-01' then x20.close/m.close - (select close from _g where date<=x20.date order by date desc limit 1)/(select close from _g where date=m.date) end,
 case when lb.mrn-m.rn>=60 or lb.md<'2026-10-01' then x60.close/m.close - (select close from _g where date<=x60.date order by date desc limit 1)/(select close from _g where date=m.date) end
from m join lb on lb.symbol_id=m.symbol_id join _s s on s.symbol_id=m.symbol_id
join _b x5 on x5.symbol_id=m.symbol_id and x5.rn=least(m.rn+5,lb.mrn)
join _b x20 on x20.symbol_id=m.symbol_id and x20.rn=least(m.rn+20,lb.mrn)
join _b x60 on x60.symbol_id=m.symbol_id and x60.rn=least(m.rn+60,lb.mrn)
left join lateral (select string_agg(k.items,';') items from sec_8k k where k.cik=s.cik
  and (k.accept_ts at time zone 'America/New_York') > (m.pd + time '16:00') and (k.accept_ts at time zone 'America/New_York') <= (m.date + time '16:00')
  and k.items <> '2.02' and k.items <> '2.02,9.01' and k.items <> '9.01,2.02') kk on true;
drop table _s; drop table _b; drop table _g;
end $function$;
