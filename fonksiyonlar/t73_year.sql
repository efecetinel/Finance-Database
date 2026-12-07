CREATE OR REPLACE FUNCTION public.t73_year(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare nrow int;
begin
  drop table if exists _b; drop table if exists _e; drop table if exists _m;
  create temp table _b on commit drop as
  select d.symbol_id, d.date, date_trunc('month',d.date)::date ym, d.open*d.adj_close/d.close o, d.low*d.adj_close/d.close l, d.adj_close c, d.open rawo,
    (d.open/d.close < 0.33 or d.open/d.close > 3) bad
  from daily_bars d join us_liq_year q on q.symbol_id=d.symbol_id and q.yr=y-1 and q.traded>=0.5*q.days and q.med_nom>=100000
  join us_universe u on u.symbol_id=d.symbol_id and u.dahil
  where d.symbol_id not in (select drop_id from us_dup_pairs where keep and drop_id is not null)
    and d.date between make_date(y,1,1) and make_date(y,12,31) and d.date>='2006-10-01' and d.date<'2026-09-01' and d.close>0 and d.adj_close>0 and d.open>0 and d.low>0;
  create temp table _m on commit drop as
  select symbol_id, ym, (array_agg(o order by date))[1] o0, (array_agg(rawo order by date))[1] rawo0, (array_agg(c order by date desc))[1] c1, max(date) d1, bool_or(bad) bad from _b group by 1,2;
  delete from _m where rawo0 < 5 or bad;
  insert into t73_res
  with s as (select * from (values ('yok',null::float),('%1',0.01),('%3',0.03),('%5',0.05),('%10',0.10)) v(stop,p)),
  h as (select distinct on (b.symbol_id, b.ym, s.stop) b.symbol_id, b.ym, s.stop, least(b.o, m.o0*(1-s.p)) ex
        from _b b join _m m using(symbol_id, ym) cross join s where s.p is not null and b.l <= m.o0*(1-s.p) order by b.symbol_id, b.ym, s.stop, b.date)
  select m.symbol_id, m.ym, s.stop, coalesce(h.ex, m.c1)/m.o0 - 1, h.ex is not null, m.d1 < (m.ym + interval '1 month' - interval '7 days')
  from _m m cross join s left join h on h.symbol_id=m.symbol_id and h.ym=m.ym and h.stop=s.stop;
  get diagnostics nrow=row_count; return nrow;
end $function$;
