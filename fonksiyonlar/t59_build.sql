CREATE OR REPLACE FUNCTION public.t59_build()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
 drop table if exists t59_bb;
 create table t59_bb as
 with b as (select date, open o, high h, low l, close c from daily_bars where symbol_id=50659 and date>='1964-10-01' and high>low),
 b2 as (select *, row_number() over w rn, greatest(h-l, abs(h-lag(c) over w), abs(l-lag(c) over w))/c trp from b window w as (order by date))
 select *, avg(trp) over (order by date rows 13 preceding) atrp from b2;
 create unique index on t59_bb(rn);
 drop table if exists t59_res;
 create table t59_res as
 with e as (select * from t59_bb where date>='1965-01-01' and rn + 20 <= (select max(rn) from t59_bb)),
 s as (select * from (values ('yok',null::float,null::float),('-%3',0.03,null),('-%5',0.05,null),('-%10',0.10,null),('-%15',0.15,null),('1 ATR',null,1.0),('2 ATR',null,2.0),('3 ATR',null,3.0),('4 ATR',null,4.0),('5 ATR',null,5.0)) v(stop,p,k)),
 x as (select e.date d, e.rn, e.c c0, e.atrp, s.stop, case when s.p is not null then e.c*(1-s.p) when s.k is not null then e.c*(1-s.k*e.atrp) end sp from e cross join s),
 f as (select x.*, (select min(b.rn) from t59_bb b where b.rn between x.rn+1 and x.rn+20 and x.sp is not null and b.l <= x.sp) hrn from x)
 select f.d, f.stop, f.atrp,
  case when f.hrn is null then ln((select c from t59_bb where rn=f.rn+20)/f.c0) else ln(least((select o from t59_bb where rn=f.hrn), f.sp)/f.c0) end ret, f.hrn - f.rn hit
 from f;
end $function$;
