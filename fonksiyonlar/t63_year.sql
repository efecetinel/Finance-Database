CREATE OR REPLACE FUNCTION public.t63_year(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare nrow int;
begin
  create temp table _sel on commit drop as
  select q.symbol_id, (date_trunc('month', q.ym) + interval '1 month')::date tym, q.qq from
   (select symbol_id, ym, ntile(5) over (partition by ym order by mom) qq from t56_m where mom is not null and px>=5) q
  where q.qq in (1,5) and extract(year from (q.ym + interval '1 month'))=y;
  create temp table _b on commit drop as
  select d.symbol_id, d.date, date_trunc('month',d.date)::date ym, d.open*d.adj_close/d.close o, d.low*d.adj_close/d.close l, d.high*d.adj_close/d.close h, d.adj_close c
  from daily_bars d join (select distinct symbol_id from _sel) s using(symbol_id)
  where d.date between make_date(y,1,1) and make_date(y,12,31) and d.date>='2006-10-01' and d.date<'2026-10-01' and d.close>0 and d.adj_close>0 and d.open>0 and d.low>0 and d.high>0;
  create temp table _m on commit drop as
  select b.symbol_id, b.ym, (array_agg(o order by date))[1] o0, (array_agg(c order by date desc))[1] c1
  from _b b join _sel s on s.symbol_id=b.symbol_id and s.tym=b.ym group by 1,2;
  insert into t63_res
  with s as (select * from (values ('yok',null::float),('%5',0.05),('%10',0.10),('%15',0.15)) v(stop,p)),
  hl as (select distinct on (b.symbol_id, b.ym, s.stop) b.symbol_id, b.ym, s.stop, least(b.o, m.o0*(1-s.p)) ex
        from _b b join _m m using(symbol_id, ym) cross join s where s.p is not null and b.l <= m.o0*(1-s.p) order by b.symbol_id, b.ym, s.stop, b.date),
  hs as (select distinct on (b.symbol_id, b.ym, s.stop) b.symbol_id, b.ym, s.stop, greatest(b.o, m.o0*(1+s.p)) ex
        from _b b join _m m using(symbol_id, ym) cross join s where s.p is not null and b.h >= m.o0*(1+s.p) order by b.symbol_id, b.ym, s.stop, b.date)
  select m.symbol_id, m.ym, s.stop, coalesce(hl.ex, m.c1)/m.o0 - 1, 1 - coalesce(hs.ex, m.c1)/m.o0
  from _m m cross join s left join hl on hl.symbol_id=m.symbol_id and hl.ym=m.ym and hl.stop=s.stop
  left join hs on hs.symbol_id=m.symbol_id and hs.ym=m.ym and hs.stop=s.stop;
  get diagnostics nrow=row_count; return nrow;
end $function$;
