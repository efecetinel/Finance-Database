CREATE OR REPLACE FUNCTION public.t57_year(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare nrow int;
begin
  create temp table _b on commit drop as
  with b as (select d.symbol_id, d.date, d.open*d.adj_close/d.close o, d.high*d.adj_close/d.close h, d.low*d.adj_close/d.close l, d.adj_close c, d.close rawc
             from daily_bars d join (select distinct symbol_id from n_sym) m using(symbol_id)
             where d.date between make_date(y-1,10,1) and make_date(y+1,3,1) and d.close>0 and d.adj_close>0 and d.low>0 and d.open>0),
  b2 as (select *, row_number() over w rn, greatest(h-l, abs(h-lag(c) over w), abs(l-lag(c) over w))/c trp from b window w as (partition by symbol_id order by date))
  select *, avg(trp) over (partition by symbol_id order by date rows 13 preceding) atrp from b2;
  create index on _b(symbol_id, rn);
  insert into t57_res
  with e as (select symbol_id, date d, rn, c c0, rawc, atrp from _b where extract(year from date)=y and abs(hashtext(symbol_id::text||date::text)) % 100 = 0 and rawc>=5 and date < '2026-09-15'),
  ok as (select e.* from e where (select count(*) from _b b where b.symbol_id=e.symbol_id and b.rn between e.rn+1 and e.rn+20)=20),
  s as (select * from (values ('yok',null::float,null::float),('-%3',0.03,null),('-%5',0.05,null),('-%8',0.08,null),('-%10',0.10,null),('-%15',0.15,null),('1 ATR',null,1.0),('2 ATR',null,2.0),('3 ATR',null,3.0)) v(stop,p,k)),
  x as (select ok.symbol_id, ok.d, ok.rn, ok.c0, s.stop, case when s.p is not null then ok.c0*(1-s.p) when s.k is not null then ok.c0*(1-s.k*ok.atrp) end sp from ok cross join s),
  f as (select x.*, (select min(b.rn) from _b b where b.symbol_id=x.symbol_id and b.rn between x.rn+1 and x.rn+20 and x.sp is not null and b.l <= x.sp) hrn from x)
  select f.symbol_id, f.d, f.stop,
    case when f.hrn is null then ln((select b.c from _b b where b.symbol_id=f.symbol_id and b.rn=f.rn+20)/f.c0)
         else ln(least((select b.o from _b b where b.symbol_id=f.symbol_id and b.rn=f.hrn), f.sp)/f.c0) end,
    f.hrn - f.rn
  from f;
  get diagnostics nrow=row_count; return nrow;
end $function$;
