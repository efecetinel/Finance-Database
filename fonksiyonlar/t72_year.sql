CREATE OR REPLACE FUNCTION public.t72_year(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare nrow int;
begin
  drop table if exists _b; drop table if exists _e; drop table if exists _m;
  create temp table _b on commit drop as
  with sy as (select l.symbol_id from us_liq_year l join us_universe u on u.symbol_id=l.symbol_id and u.dahil
              where l.yr=y-1 and l.traded>=0.5*l.days and l.med_nom>=100000
              and l.symbol_id not in (select drop_id from us_dup_pairs where keep and drop_id is not null)),
  b as (select d.symbol_id, d.date, d.open*d.adj_close/d.close o, d.high*d.adj_close/d.close h, d.low*d.adj_close/d.close l, d.adj_close c, d.close rawc,
          (d.open/d.close < 0.33 or d.open/d.close > 3) bad
        from daily_bars d join sy using(symbol_id)
        where d.date between make_date(y-1,10,1) and make_date(y+1,3,1) and d.close>0 and d.adj_close>0 and d.low>0 and d.open>0),
  b2 as (select *, row_number() over w rn, max(date) over (partition by symbol_id) lastd,
          greatest(h-l, abs(h-lag(c) over w), abs(l-lag(c) over w))/c trp from b window w as (partition by symbol_id order by date))
  select *, avg(trp) over (partition by symbol_id order by date rows 13 preceding) atrp from b2;
  create index on _b(symbol_id, rn);
  create temp table _e on commit drop as
  select e.symbol_id, e.date d, e.rn, e.c c0, e.atrp, e.lastd,
    (select max(b.rn) from _b b where b.symbol_id=e.symbol_id and b.rn between e.rn+1 and e.rn+20) lrn
  from _b e where extract(year from e.date)=y and abs(hashtext(e.symbol_id::text||e.date::text)) % 100 = 0 and e.rawc>=5 and e.date < '2026-08-01' and e.rn>14;
  delete from _e where lrn is null or ((lrn-rn)<20 and lastd >= '2026-10-01')
    or exists (select 1 from _b b where b.symbol_id=_e.symbol_id and b.rn between _e.rn and _e.lrn and b.bad);
  insert into t72_res
  with s as (select * from (values ('yok',null::float,null::float),('-%3',0.03,null),('-%5',0.05,null),('-%8',0.08,null),('-%10',0.10,null),('-%15',0.15,null),
       ('1 ATR',null,1.0),('2 ATR',null,2.0),('3 ATR',null,3.0),('4 ATR',null,4.0),('5 ATR',null,5.0),('6 ATR',null,6.0),('8 ATR',null,8.0)) v(stop,p,k)),
  x as (select e.*, s.stop, case when s.p is not null then e.c0*(1-s.p) when s.k is not null then e.c0*(1-s.k*e.atrp) end sp from _e e cross join s),
  f as (select x.*, (select min(b.rn) from _b b where b.symbol_id=x.symbol_id and b.rn between x.rn+1 and x.lrn and x.sp is not null and b.l <= x.sp) hrn from x)
  select f.symbol_id, f.d, f.stop,
    case when f.hrn is null then ln((select b.c from _b b where b.symbol_id=f.symbol_id and b.rn=f.lrn)/f.c0)
         else ln(least((select b.o from _b b where b.symbol_id=f.symbol_id and b.rn=f.hrn), f.sp)/f.c0) end,
    f.hrn - f.rn, (f.lrn-f.rn)<20
  from f;
  get diagnostics nrow=row_count; return nrow;
end $function$;
