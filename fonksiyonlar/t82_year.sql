CREATE OR REPLACE FUNCTION public.t82_year(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare nrow int;
begin
 drop table if exists _b; drop table if exists _g;
 create temp table _b on commit drop as
 select b.symbol_id, b.date, b.adj_close c, b.close rawc, b.volume, row_number() over w rn, lag(b.adj_close) over w pc, lag(b.close) over w prawc,
   avg(b.volume) over (partition by b.symbol_id order by b.date rows between 20 preceding and 1 preceding) av, max(b.date) over (partition by b.symbol_id) lastd
 from daily_bars b join (select distinct symbol_id from uni_sp500 where start_date < make_date(y+1,1,1) and (end_date is null or end_date > make_date(y,1,1))) s using(symbol_id)
 where b.date between make_date(y,1,1)-45 and make_date(y+1,1,1)+45 and b.close>0 and b.adj_close>0
 window w as (partition by b.symbol_id order by b.date);
 create index on _b(symbol_id,rn); analyze _b;
 create temp table _g on commit drop as select date, close, close/lag(close) over (order by date)-1 gr from daily_bars where symbol_id=50659 and date between make_date(y,1,1)-45 and make_date(y+1,1,1)+45;
 create index on _g(date);
 insert into t82_ev
 with m as (select b.*, b.c/b.pc-1-g.gr r, b.volume/nullif(b.av,0) vr from _b b join _g g on g.date=b.date
   where b.date>=make_date(y,1,1) and b.date<make_date(y+1,1,1) and b.date<='2026-08-31' and b.prawc>=5 and b.c/b.pc-1-g.gr>=0.05 and b.volume>=2*b.av
   and exists (select 1 from uni_sp500 s where s.symbol_id=b.symbol_id and s.start_date<=b.date and (s.end_date is null or s.end_date>b.date))
   and not exists (select 1 from q_ev e where e.symbol_id=b.symbol_id and e.d between b.date-1 and b.date+3)
   and not exists (select 1 from q_k202 k where k.symbol_id=b.symbol_id and k.et >= b.date-4 and k.et < b.date + time '16:00')),
 lb as (select symbol_id, max(rn) mrn from _b group by 1)
 select m.symbol_id, m.date, m.rn, m.r, m.vr,
  x1.c/m.c - (select close from _g where date<=x1.date order by date desc limit 1)/(select close from _g where date=m.date),
  x5.c/m.c - (select close from _g where date<=x5.date order by date desc limit 1)/(select close from _g where date=m.date),
  x20.c/m.c - (select close from _g where date<=x20.date order by date desc limit 1)/(select close from _g where date=m.date),
  (lb.mrn-m.rn)<20 and m.lastd < '2026-10-01'
 from m join lb on lb.symbol_id=m.symbol_id
 join _b x1 on x1.symbol_id=m.symbol_id and x1.rn=least(m.rn+1,lb.mrn)
 join _b x5 on x5.symbol_id=m.symbol_id and x5.rn=least(m.rn+5,lb.mrn)
 join _b x20 on x20.symbol_id=m.symbol_id and x20.rn=least(m.rn+20,lb.mrn)
 where lb.mrn>m.rn and ((lb.mrn-m.rn)>=20 or m.lastd < '2026-10-01');
 get diagnostics nrow=row_count; return nrow;
end $function$;
