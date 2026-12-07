CREATE OR REPLACE FUNCTION public.t78_build()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Test 78: Faz I tabanı kırılımı sonrası 21/63/126 gün getiri, S&P eşit ağırlık tabanına göre
declare spy bigint;
begin
  select id into spy from symbols where code='SPY' limit 1;
  drop table if exists t78_cal; create table t78_cal as select date d, row_number() over (order by date) k from daily_bars where symbol_id=spy;
  create index on t78_cal(d); create index on t78_cal(k);
  drop table if exists t78;
  create table t78 as
  with e as (
    select b.symbol_id, b.end_d wk, b.dir, (select min(c.d) from t78_cal c where c.d >= b.end_d + 7) entry_d
    from base_ev b where b.dir is not null)
  select e.*, c.k from e join t78_cal c on c.d = e.entry_d
  where exists (select 1 from sp500_periods p where p.symbol_id=e.symbol_id and e.entry_d between p.date_from and coalesce(p.date_to, '2100-01-01'));
  alter table t78 add column r21 float8, add column r63 float8, add column r126 float8, add column b21 float8, add column b63 float8, add column b126 float8;
  -- olay getirisi: giriş açılışı (düzeltilmiş) -> h gün sonraki kapanış (yoksa öncesindeki son kapanış)
  update t78 t set
    r21 = (select x.adj_close from daily_bars x where x.symbol_id=t.symbol_id and x.date <= (select d from t78_cal where k=t.k+20) order by x.date desc limit 1) / o.ao - 1,
    r63 = (select x.adj_close from daily_bars x where x.symbol_id=t.symbol_id and x.date <= (select d from t78_cal where k=t.k+62) order by x.date desc limit 1) / o.ao - 1,
    r126 = (select x.adj_close from daily_bars x where x.symbol_id=t.symbol_id and x.date <= (select d from t78_cal where k=t.k+125) order by x.date desc limit 1) / o.ao - 1
  from (select y.symbol_id, y.date, y.open * y.adj_close / nullif(y.close,0) ao from daily_bars y) o
  where o.symbol_id=t.symbol_id and o.date=t.entry_d;
  -- taban: aynı giriş günü tüm S&P üyeleri
  drop table if exists t78_base;
  create table t78_base as
  with dd as (select distinct entry_d, k from t78),
  m as (select dd.entry_d, dd.k, p.symbol_id, y.open * y.adj_close / nullif(y.close,0) ao from dd join sp500_periods p on dd.entry_d between p.date_from and coalesce(p.date_to,'2100-01-01') join daily_bars y on y.symbol_id=p.symbol_id and y.date=dd.entry_d)
  select m.entry_d,
    avg((select x.adj_close from daily_bars x where x.symbol_id=m.symbol_id and x.date <= (select d from t78_cal where k=m.k+20) order by x.date desc limit 1)/m.ao - 1) b21,
    avg((select x.adj_close from daily_bars x where x.symbol_id=m.symbol_id and x.date <= (select d from t78_cal where k=m.k+62) order by x.date desc limit 1)/m.ao - 1) b63,
    avg((select x.adj_close from daily_bars x where x.symbol_id=m.symbol_id and x.date <= (select d from t78_cal where k=m.k+125) order by x.date desc limit 1)/m.ao - 1) b126,
    count(*) nb
  from m group by m.entry_d;
  update t78 t set b21=b.b21, b63=b.b63, b126=b.b126 from t78_base b where b.entry_d=t.entry_d;
  -- ufku veri sonunu aşanlar boş
  update t78 set r21=null, b21=null where k+20 > (select max(k) from t78_cal);
  update t78 set r63=null, b63=null where k+62 > (select max(k) from t78_cal);
  update t78 set r126=null, b126=null where k+125 > (select max(k) from t78_cal);
  insert into runner_settings(key,value) values ('t78_done', now()::text) on conflict (key) do update set value=excluded.value;
end $function$;
