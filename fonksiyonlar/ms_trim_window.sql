CREATE OR REPLACE FUNCTION public.ms_trim_window()
 RETURNS bigint
 LANGUAGE plpgsql
AS $function$
-- Mid/small-only hisselerde fiyat yalnız liste penceresinde tutulur (Efe onayı 2026-11-08):
-- [ilk liste yılı - 1, 1 Ocak] .. [son liste yılı + 1, 31 Aralık]. İlk yılın bir önceki yılı (geriye bakış) verisi zayıfsa
-- (ms_quality: hacimli gün <%95, düz bar >%5 ya da medyan nominal < 250 bin $) pencere liste yılından başlar.
-- S&P 500 üyeliği olan hisselere dokunulmaz. Olay öncesi seriler (_pre) devam sembolünün penceresini kullanır.
-- Silinen barlar daily_bars_deleted'a yedeklenir.
declare n bigint;
begin
  perform set_config('statement_timeout','0',true);
  create temp table if not exists _w as
    select m.symbol_id,
      make_date(min(m.year) - case when coalesce((select q.days>0 and q.voldays::float/q.days>=0.95 and q.flat::float/q.days<=0.05 and q.med_nv>=250000
          from ms_quality q where q.symbol_id=m.symbol_id and q.year=(select min(year) from ms_members x where x.symbol_id=m.symbol_id) and q.yy=q.year-1), true) then 1 else 0 end, 1, 1) a,
      make_date(max(m.year)+1,12,31) b
    from ms_members m where not exists (select 1 from sp500_periods p where p.symbol_id=m.symbol_id) group by 1;
  insert into _w select s.id, w.a, w.b from symbols s join symbols d on d.exchange=s.exchange and d.code=s.extra->'spin_off'->>'devam' join _w w on w.symbol_id=d.id
    where s.extra ? 'spin_off' and not exists (select 1 from sp500_periods p where p.symbol_id=s.id);
  with d as (delete from daily_bars b using _w w where b.symbol_id=w.symbol_id and (b.date < w.a or b.date > w.b)
    returning b.symbol_id,b.date,b.open,b.high,b.low,b.close,b.adj_close,b.volume,b.split_factor,b.adj_factor,b.vol_factor)
  insert into daily_bars_deleted select d.*, now(), 'mid/small liste penceresi dışı' from d;
  get diagnostics n = row_count;
  drop table _w;
  return n;
end $function$;
