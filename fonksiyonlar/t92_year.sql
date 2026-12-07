CREATE OR REPLACE FUNCTION public.t92_year(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare nrow int; r record; ls int:=-1; atr float8; n int; trsum float8;
begin
 drop table if exists _s; drop table if exists _b; drop table if exists _g; drop table if exists _a; drop table if exists _m;
 create temp table _s on commit drop as select distinct symbol_id::int symbol_id from uni_sp500 where start_date < make_date(y+1,1,1) and (end_date is null or end_date > make_date(y,1,1));
 create temp table _b on commit drop as
 select b.symbol_id, b.date, b.adj_close c, b.close rawc, b.high*b.adj_close/b.close h, b.low*b.adj_close/b.close l, b.volume v,
  row_number() over w rn, lag(b.adj_close) over w pc, lag(b.close) over w prawc, max(b.date) over (partition by b.symbol_id) lastd
 from daily_bars b join _s using(symbol_id)
 where b.date between make_date(y-1,1,1) and make_date(y+1,2,15) and b.close>0 and b.adj_close>0 and b.high>0 and b.low>0
 window w as (partition by b.symbol_id order by b.date);
 create index on _b(symbol_id, rn);
 -- ATR (Wilder 14) sırayla
 create temp table _a (symbol_id int, rn int, atr float8) on commit drop;
 for r in select symbol_id, rn, greatest(h-l, abs(h-coalesce(pc,c)), abs(l-coalesce(pc,c))) tr from _b order by symbol_id, rn loop
  if r.symbol_id<>ls then ls:=r.symbol_id; n:=0; trsum:=0; atr:=null; end if;
  n:=n+1;
  if n<=14 then trsum:=trsum+r.tr; if n=14 then atr:=trsum/14; end if;
  else atr:=(atr*13+r.tr)/14; end if;
  insert into _a values (r.symbol_id, r.rn, atr);
 end loop;
 create index on _a(symbol_id, rn); analyze _b; analyze _a;
 create temp table _g on commit drop as select date, close, row_number() over (order by date) grn from daily_bars where symbol_id=50659 and date between make_date(y-1,1,1) and make_date(y+1,2,15);
 create index on _g(date); create index on _g(grn);
 create temp table _m on commit drop as
 select b.*, a.atr, g.grn,
  stddev(b.c/b.pc-1) over (partition by b.symbol_id order by b.rn rows between 65 preceding and 6 preceding) sig,
  lag(b.c,5) over w c5,
  max(b.v) over (partition by b.symbol_id order by b.rn rows between 4 preceding and current row) vmax5,
  avg(b.v) over (partition by b.symbol_id order by b.rn rows between 25 preceding and 6 preceding) av20,
  avg(b.c) over (partition by b.symbol_id order by b.rn rows between 49 preceding and current row) ma50,
  avg(b.c) over (partition by b.symbol_id order by b.rn rows between 199 preceding and current row) ma200,
  count(*) over (partition by b.symbol_id order by b.rn rows between 199 preceding and current row) n200
 from _b b join _a a using(symbol_id, rn) join _g g on g.date=b.date
 window w as (partition by b.symbol_id order by b.rn);
 drop table if exists _c; drop table if exists _c0;
 create temp table _c0 on commit drop as
 select m.*, lag(m.ma200,5) over w ma200_5, lag(m.n200,5) over w n200_5, lag(m.c,5) over w cl5,
  (m.c/m.c5-1) - (g0.close/g5.close-1) d5, case when m.atr>0 and m.rn>=60 then (m.c/m.ma50-1)/(m.atr/m.c) end mult
 from _m m left join _g g0 on g0.grn=m.grn left join _g g5 on g5.grn=m.grn-5 window w as (partition by m.symbol_id order by m.rn);
 create temp table _c on commit drop as
 select x.*, lag(x.fcap) over w pcap, lag(x.fatr) over w patr from (
  select c0.*, coalesce(c0.sig is not null and c0.c5 is not null and c0.d5 <= -2*c0.sig*sqrt(5) and c0.vmax5 >= 2*c0.av20 and c0.n200_5=200 and c0.cl5 > c0.ma200_5, false) fcap,
   coalesce(c0.mult <= -5, false) fatr from _c0 c0) x window w as (partition by x.symbol_id order by x.rn);
 delete from _c where not (date>=make_date(y,1,1) and date<make_date(y+1,1,1) and date<='2026-08-31' and prawc>=5 and c/pc between 0.33 and 3
   and exists (select 1 from uni_sp500 s where s.symbol_id=_c.symbol_id and s.start_date<=_c.date and (s.end_date is null or s.end_date>_c.date)));
 insert into t92_tr
 with sg as (
  select 'cap' typ, c.symbol_id, c.date d, c.rn, c.d5 val from _c c where c.fcap and not coalesce(c.pcap,false)
  union all
  select 'atr5', c.symbol_id, c.date, c.rn, c.mult from _c c where c.fatr and not coalesce(c.patr,true)),
 lb as (select symbol_id, max(rn) mrn from _b group by 1)
 select s.typ, s.symbol_id, s.d, s.val,
  x1.c/b0.c-1, x3.c/b0.c-1, x5.c/b0.c-1, x10.c/b0.c-1, x20.c/b0.c-1,
  (select close from _g where date<=x1.date order by date desc limit 1)/g0.close-1,
  (select close from _g where date<=x3.date order by date desc limit 1)/g0.close-1,
  (select close from _g where date<=x5.date order by date desc limit 1)/g0.close-1,
  (select close from _g where date<=x10.date order by date desc limit 1)/g0.close-1,
  (select close from _g where date<=x20.date order by date desc limit 1)/g0.close-1,
  (lb.mrn-s.rn)<20
 from sg s join lb using(symbol_id) join _b b0 on b0.symbol_id=s.symbol_id and b0.rn=s.rn join _g g0 on g0.date=s.d
 join _b x1 on x1.symbol_id=s.symbol_id and x1.rn=least(s.rn+1,lb.mrn)
 join _b x3 on x3.symbol_id=s.symbol_id and x3.rn=least(s.rn+3,lb.mrn)
 join _b x5 on x5.symbol_id=s.symbol_id and x5.rn=least(s.rn+5,lb.mrn)
 join _b x10 on x10.symbol_id=s.symbol_id and x10.rn=least(s.rn+10,lb.mrn)
 join _b x20 on x20.symbol_id=s.symbol_id and x20.rn=least(s.rn+20,lb.mrn)
 where lb.mrn>s.rn and ((lb.mrn-s.rn)>=20 or b0.lastd<'2026-10-01');
 get diagnostics nrow=row_count; return nrow;
end $function$;
