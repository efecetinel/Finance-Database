CREATE OR REPLACE FUNCTION public.t77_year(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare nrow int;
begin
  drop table if exists _b; drop table if exists _m;
  create temp table _b on commit drop as
  select d.symbol_id, d.date, date_trunc('month',d.date)::date ym, d.open*d.adj_close/d.close o, d.low*d.adj_close/d.close l, d.adj_close c,
    (d.open/d.close < 0.33 or d.open/d.close > 3) bad
  from daily_bars d join (select distinct symbol_id from uni_sp500 where start_date < make_date(y+1,1,1) and (end_date is null or end_date > make_date(y,1,1))) s using(symbol_id)
  where d.date between make_date(y,1,1) and make_date(y,12,31) and d.date<'2026-09-01' and d.close>0 and d.adj_close>0 and d.open>0 and d.low>0;
  create temp table _m on commit drop as
  select symbol_id, ym, (array_agg(o order by date))[1] o0, (array_agg(c order by date desc))[1] c1, min(date) d0, bool_or(bad) bad from _b group by 1,2;
  delete from _m where bad or not exists (select 1 from uni_sp500 s where s.symbol_id=_m.symbol_id and s.start_date<=_m.d0 and (s.end_date is null or s.end_date>_m.d0));
  insert into t77_res
  with s as (select * from (values ('yok',null::float),('%1',0.01),('%3',0.03),('%5',0.05),('%10',0.10)) v(stop,p)),
  h as (select distinct on (b.symbol_id, b.ym, s.stop) b.symbol_id, b.ym, s.stop, least(b.o, m.o0*(1-s.p)) ex
        from _b b join _m m using(symbol_id, ym) cross join s where s.p is not null and b.l <= m.o0*(1-s.p) order by b.symbol_id, b.ym, s.stop, b.date)
  select m.symbol_id, m.ym, s.stop, coalesce(h.ex, m.c1)/m.o0 - 1, h.ex is not null
  from _m m cross join s left join h on h.symbol_id=m.symbol_id and h.ym=m.ym and h.stop=s.stop;
  get diagnostics nrow=row_count; return nrow;
end $function$;
