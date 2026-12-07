CREATE OR REPLACE FUNCTION public.t88_year(y integer, u text)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare nrow int;
begin
 drop table if exists _s; drop table if exists _b; drop table if exists _g; drop table if exists _c;
 if u='sp' then
  create temp table _s on commit drop as select distinct symbol_id::int symbol_id from uni_sp500 where start_date < make_date(y+1,1,1) and (end_date is null or end_date > make_date(y,1,1));
 else
  create temp table _s on commit drop as select distinct symbol_id from uni_russell where yr in (y-1,y) and grp in ('R1000','R2000');
 end if;
 create temp table _b on commit drop as
 select b.symbol_id, b.date, b.adj_close c, b.close rawc, b.volume v, row_number() over w rn,
  lag(b.adj_close) over w pc, lag(b.close) over w prawc,
  avg(b.adj_close) over (partition by b.symbol_id order by b.date rows between 199 preceding and current row) ma,
  count(*) over (partition by b.symbol_id order by b.date rows between 199 preceding and current row) nma,
  avg(b.close*b.volume) over (partition by b.symbol_id order by b.date rows between 20 preceding and 1 preceding) nom20,
  max(b.date) over (partition by b.symbol_id) lastd
 from daily_bars b join _s using(symbol_id)
 where b.date between make_date(y-1,1,1) and make_date(y+1,1,20) and b.close>0 and b.adj_close>0
 window w as (partition by b.symbol_id order by b.date);
 create index on _b(symbol_id, rn); analyze _b;
 create temp table _g on commit drop as select date, close from daily_bars where symbol_id=50659 and date between make_date(y-1,12,1) and make_date(y+1,1,20);
 create index on _g(date);
 -- aday günler: üye, 200 GOH üstü, fiyat, hacim
 create temp table _c on commit drop as
 select b.* from _b b
 where b.date>=make_date(y,1,1) and b.date<make_date(y+1,1,1) and b.date<='2026-08-31'
  and b.nma=200 and b.c>b.ma and b.prawc>=5 and b.c/b.pc between 0.33 and 3
  and (u='sp' or b.nom20>=1000000)
  and (case when u='sp' then exists (select 1 from uni_sp500 s where s.symbol_id=b.symbol_id and s.start_date<=b.date and (s.end_date is null or s.end_date>b.date))
       else exists (select 1 from uni_russell r where r.symbol_id=b.symbol_id and r.grp in ('R1000','R2000') and r.yr = case when extract(month from b.date)>=6 then extract(year from b.date)::int else extract(year from b.date)::int-1 end)
        and not exists (select 1 from uni_sp500 s where s.symbol_id=b.symbol_id and s.start_date<=b.date and (s.end_date is null or s.end_date>b.date)) end);
 create index on _c(symbol_id, rn); analyze _c;
 -- çıkış fiyatları
 drop table if exists _x;
 create temp table _x on commit drop as
 with lb as (select symbol_id, max(rn) mrn from _b group by 1)
 select c.symbol_id, c.date d, c.rn, c.c, lb.mrn, c.lastd,
  x1.c c1, x3.c c3, x5.c c5, x1.date d1, x3.date d3, x5.date d5
 from _c c join lb using(symbol_id)
 join _b x1 on x1.symbol_id=c.symbol_id and x1.rn=least(c.rn+1,lb.mrn)
 join _b x3 on x3.symbol_id=c.symbol_id and x3.rn=least(c.rn+3,lb.mrn)
 join _b x5 on x5.symbol_id=c.symbol_id and x5.rn=least(c.rn+5,lb.mrn)
 where lb.mrn>c.rn and ((lb.mrn-c.rn)>=5 or c.lastd < '2026-10-01');
 -- taban (rastgele gün)
 insert into t88_base
 select u, date_trunc('month',x.d)::date, count(*),
  sum(x.c1/x.c - (select close from _g where date<=x.d1 order by date desc limit 1)/g0.close),
  sum(x.c3/x.c - (select close from _g where date<=x.d3 order by date desc limit 1)/g0.close),
  sum(x.c5/x.c - (select close from _g where date<=x.d5 order by date desc limit 1)/g0.close)
 from _x x join _g g0 on g0.date=x.d group by 1,2;
 -- sinyaller: RSI(2)
 insert into t88_tr
 with r as (
  select x.symbol_id, x.d, x.rn,
   sum(greatest(h.c-h.pc,0)*power(0.5, x.rn-h.rn+1)) au, sum(greatest(h.pc-h.c,0)*power(0.5, x.rn-h.rn+1)) ad
  from _x x join _b h on h.symbol_id=x.symbol_id and h.rn between x.rn-9 and x.rn and h.pc is not null
  group by 1,2,3)
 select u, x.symbol_id, x.d, x.rn, 100*r.au/nullif(r.au+r.ad,0),
  x.c1/x.c-1, x.c3/x.c-1, x.c5/x.c-1,
  (select close from _g where date<=x.d1 order by date desc limit 1)/g0.close-1,
  (select close from _g where date<=x.d3 order by date desc limit 1)/g0.close-1,
  (select close from _g where date<=x.d5 order by date desc limit 1)/g0.close-1,
  (x.mrn-x.rn)<5
 from _x x join r using(symbol_id, d, rn) join _g g0 on g0.date=x.d
 where 100*r.au/nullif(r.au+r.ad,0) < 5;
 get diagnostics nrow=row_count; return nrow;
end $function$;
