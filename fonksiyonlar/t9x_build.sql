CREATE OR REPLACE FUNCTION public.t9x_build(y integer, tbl text)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; ls bigint:=-1; atr float8; n int; trsum float8; nrow int;
begin
 drop table if exists _cl; drop table if exists _b; drop table if exists _a;
 create temp table _cl on commit drop as
  select distinct on (c.symbol_id, c.quarter) c.symbol_id, c.quarter, c.reported, c.report_time, c.surprise_pct,
   exists(select 1 from av19_cand k where k.keep and k.symbol_id=c.symbol_id and k.quarter=c.quarter) ev
  from av19_calls c
  where c.reported>=make_date(y,1,1) and c.reported<make_date(y+1,1,1)
   and exists(select 1 from av19 a where a.symbol_id=c.symbol_id and a.quarter=c.quarter and jsonb_typeof(a.body->'transcript')='array' and jsonb_array_length(a.body->'transcript')>0 and a.bad is null)
  order by c.symbol_id, c.quarter, c.reported;
 create temp table _b on commit drop as
  select b.symbol_id, b.date, b.adj_close c, b.high*b.adj_close/b.close h, b.low*b.adj_close/b.close l,
   row_number() over w rn, lag(b.adj_close) over w pc
  from daily_bars b where b.symbol_id in (select symbol_id from _cl)
   and b.date between make_date(y-1,6,1) and make_date(y+1,8,31) and b.close>0 and b.adj_close>0 and b.high>0 and b.low>0
  window w as (partition by b.symbol_id order by b.date);
 create index on _b(symbol_id, rn); create index on _b(symbol_id, date);
 create temp table _a (symbol_id bigint, rn int, atr float8) on commit drop;
 for r in select symbol_id, rn, greatest(h-l, abs(h-coalesce(pc,c)), abs(l-coalesce(pc,c))) tr from _b order by symbol_id, rn loop
  if r.symbol_id<>ls then ls:=r.symbol_id; n:=0; trsum:=0; atr:=null; end if;
  n:=n+1;
  if n<=14 then trsum:=trsum+r.tr; if n=14 then atr:=trsum/14; end if; else atr:=(atr*13+r.tr)/14; end if;
  insert into _a values (r.symbol_id, r.rn, atr);
 end loop;
 create index on _a(symbol_id, rn);
 execute format('drop table if exists %I', tbl);
 execute format($q$create table %I as
  select cl.symbol_id, cl.quarter, cl.reported, cl.report_time, cl.surprise_pct, cl.ev, b0.date d0, b0.c c0, a.atr,
   (select c from _b where symbol_id=b0.symbol_id and rn=b0.rn+21) c21,
   (select c from _b where symbol_id=b0.symbol_id and rn=b0.rn+63) c63,
   (select c from _b where symbol_id=b0.symbol_id and rn=b0.rn+126) c126,
   (select max(abs(c/pc-1)) from _b where symbol_id=b0.symbol_id and rn between b0.rn+1 and b0.rn+126) maxabs
  from _cl cl
  join lateral (select * from _b where symbol_id=cl.symbol_id and (date>cl.reported or (date=cl.reported and cl.report_time in ('pre-market','BeforeMarket'))) order by date limit 1) b0 on true
  left join _a a on a.symbol_id=b0.symbol_id and a.rn=b0.rn-1
  where exists(select 1 from sp500_periods p where p.symbol_id=cl.symbol_id and p.date_from<=b0.date and (p.date_to is null or p.date_to>=b0.date))$q$, tbl);
 execute format('select count(*) from %I', tbl) into nrow; return nrow;
end $function$;
