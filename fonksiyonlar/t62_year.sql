CREATE OR REPLACE FUNCTION public.t62_year(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare nrow int;
begin
  create temp table _b on commit drop as
  with sy as (select l.symbol_id from us_liq_year l join us_universe u on u.symbol_id=l.symbol_id and u.dahil
              where l.yr=y and l.traded>=0.5*l.days and l.med_nom>=100000
              and l.symbol_id not in (select drop_id from us_dup_pairs where keep and drop_id is not null)),
  b as (select d.symbol_id, d.date, d.open*d.adj_close/d.close o, d.low*d.adj_close/d.close l, d.adj_close c, d.close rawc
        from daily_bars d join sy using(symbol_id)
        where d.date between make_date(y,1,1) and make_date(y+1,3,1) and d.close>0 and d.adj_close>0 and d.low>0 and d.open>0)
  select *, row_number() over (partition by symbol_id order by date) rn, max(date) over (partition by symbol_id) lastd from b;
  create index on _b(symbol_id, rn);
  create temp table _e on commit drop as
  select symbol_id, date d, rn, c c0, lastd from _b
  where extract(year from date)=y and abs(hashtext(symbol_id::text||date::text)) % 100 = 0 and rawc>=5 and date < '2026-09-01';
  -- son 20 gün içinde veri bitiyor ve yıl sonu değilse borsadan çıkma sayılır; yıl sonu kesintisi için sonraki yıl verisi zaten var (mart''a kadar)
  insert into t62_res
  with s as (select * from (values ('yok',null::float),('-%5',0.05),('-%10',0.10),('-%15',0.15),('-%20',0.20)) v(stop,p)),
  x as (select e.*, s.stop, e.c0*(1-s.p) sp, (select max(b.rn) from _b b where b.symbol_id=e.symbol_id and b.rn between e.rn+1 and e.rn+20) lrn from _e e cross join s),
  f as (select x.*, (select min(b.rn) from _b b where b.symbol_id=x.symbol_id and b.rn between x.rn+1 and x.rn+20 and x.sp is not null and b.l <= x.sp) hrn from x where x.lrn is not null)
  select f.symbol_id, f.d, f.stop,
    case when f.hrn is null then ln((select b.c from _b b where b.symbol_id=f.symbol_id and b.rn=f.lrn)/f.c0)
         else ln(least((select b.o from _b b where b.symbol_id=f.symbol_id and b.rn=f.hrn), f.sp)/f.c0) end,
    f.hrn - f.rn, (f.lrn - f.rn) < 20
  from f;
  get diagnostics nrow=row_count; return nrow;
end $function$;
