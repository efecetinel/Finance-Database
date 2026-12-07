CREATE OR REPLACE FUNCTION public.dq_run(p_symbol integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare last_d date;
begin
  delete from dq_flags where symbol_id=p_symbol;
  select max(date) into last_d from daily_bars where symbol_id=p_symbol;
  -- Düz bar: O=H=L=C ardışık ≥5 bar (son 90 günde ise şüpheli)
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(date), max(date), 'düz bar', case when max(date) >= last_d - 90 then 'şüpheli' else 'uyarı' end,
    'Sadece kapanış fiyatı var (açılış/yüksek/düşük yok), '||count(*)||' bar'
  from (select date, flat, sum(case when flat then 0 else 1 end) over (order by date) g
        from (select date, (high=low and open=close) flat from daily_bars where symbol_id=p_symbol) a) b
  where flat group by g having count(*)>=5;
  -- Hacim yok: ardışık ≥5 bar
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(date), max(date), 'hacim yok', 'uyarı', 'Hacim verisi yok, '||count(*)||' bar'
  from (select date, nov, sum(case when nov then 0 else 1 end) over (order by date) g
        from (select date, coalesce(volume,0)=0 nov from daily_bars where symbol_id=p_symbol) a) b
  where nov group by g having count(*)>=5;
  -- Hacim kırılması: sonraki 60 günün medyan hacmi önceki 60 günün medyanının %15'inden az (kaynak/birim değişimi; medyan tek günlük patlamalardan etkilenmez)
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(date), max(date), 'hacim kırılması', 'şüpheli',
    'Hacim seviyesi kalıcı düştü: önceki 60 gün medyan '||round(max(prev)::numeric)||', sonraki 60 gün medyan '||round(min(nxt)::numeric)
  from (select date, prev, nxt, hit, sum(case when hit then 0 else 1 end) over (order by date) g
        from (select date, arr_median(pa) prev, arr_median(na) nxt,
                     coalesce(cardinality(pa)=60 and cardinality(na)=60 and arr_median(pa)>0 and arr_median(na) < arr_median(pa)*0.15, false) hit
              from (select date, array_agg((volume*coalesce(vol_factor,1))::float8) over (order by date rows between 60 preceding and 1 preceding) pa,
                           array_agg((volume*coalesce(vol_factor,1))::float8) over (order by date rows between current row and 59 following) na
                    from daily_bars where symbol_id=p_symbol) w) a) b
  where hit group by g;
  -- Büyük günlük hareket (düzeltilmiş fiyatla |getiri| > %15): gözle kontrol
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, date, date, 'büyük hareket', 'uyarı', 'Günlük değişim %'||round((100*r)::numeric,1)||' — gözle kontrol et'
  from (select date, (p/nullif(lag(p) over (order by date),0)-1)::float8 r
        from (select date, close*coalesce(adj_factor,1) p from daily_bars where symbol_id=p_symbol) x) a where abs(r)>0.15;
  -- Tarih boşluğu > 7 takvim günü
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, pd, date, 'tarih boşluğu', 'uyarı', (date-pd)||' gün veri yok'
  from (select date, lag(date) over (order by date) pd from daily_bars where symbol_id=p_symbol) a where date-pd>7;
  -- Bozuk fiyat
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, date, date, 'bozuk fiyat', 'şüpheli', 'Fiyat sıfır/negatif ya da yüksek < düşük'
  from daily_bars where symbol_id=p_symbol and (close<=0 or low<=0 or high<low);
  -- Split kaydı ham fiyatta görünmüyor (düzeltmede yok sayıldı)
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, date, date, 'split görünmüyor', 'uyarı', kind||' '||ratio||' kaydı var ama ham fiyatta sıçrama yok; düzeltmede kullanılmadı'
  from corp_splits where symbol_id=p_symbol and in_price = false;
  -- Spin-off düzeltmesi tutmuyor: spin-off günü düzeltilmiş getiri |%10|'dan büyük
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, x.d, x.d, 'spin-off', 'şüpheli', 'Spin-off ('||x.ratio||') günü düzeltilmiş fiyat %'||round((100*x.r)::numeric,1)||' değişti; bu günü içeren getiriler güvenilmez'
  from (select s.date d, s.ratio,
          ((select close*adj_factor from daily_bars where symbol_id=p_symbol and date>=s.date order by date limit 1) /
           nullif((select close*adj_factor from daily_bars where symbol_id=p_symbol and date<s.date order by date desc limit 1),0) - 1)::float8 r
        from corp_splits s where s.symbol_id=p_symbol and s.kind='spin-off') x where abs(x.r) > 0.10;
  -- Düzeltme farkı: bizim düzeltilmiş kapanış EODHD'den %2'den fazla farklı
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(date), max(date), 'düzeltme farkı', 'uyarı',
    'EODHD''nin kendi düzeltmesi farklı (bizim hesap esas) (en çok %'||round((100*max(abs(r-1)))::numeric,1)||'), '||count(*)||' bar'
  from (select date, r, bad, sum(case when bad then 0 else 1 end) over (order by date) g
        from (select date, r, abs(r - 1) > 0.02 bad
              from (select date, (close*adj_factor/nullif(adj_close,0))::float8
                      / first_value((close*adj_factor/nullif(adj_close,0))::float8) over (order by date desc) r
                    from daily_bars where symbol_id=p_symbol and adj_factor is not null and adj_close > 0) z) a) b
  where bad group by g;
  -- Düşük likidite: 20 günlük ort. nominal hacim (ham fiyat × ham hacim) < $5M, en az 20 bar
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(date), max(date), 'düşük likidite', 'uyarı', '20 günlük ort. nominal hacim $5M altında, '||count(*)||' bar'
  from (select date, low_liq, sum(case when low_liq then 0 else 1 end) over (order by date) g
        from (select date, avg(close*volume*coalesce(vol_factor,1)*coalesce(split_factor,1)) over (order by date rows between 19 preceding and current row) < 5e6 low_liq
              from daily_bars where symbol_id=p_symbol) a) b
  where low_liq and exists (select 1 from symbols where id=p_symbol and market <> 'Endeks') group by g having count(*) >= 20;
  -- Çift kayıt: aynı gün hem split/spin-off hem temettü (temettü yok sayıldı)
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, date, date, 'çift kayıt', 'uyarı', 'Aynı gün split/spin-off ve $'||round(value::numeric,2)||' temettü kaydı var; temettü yok sayıldı'
  from corp_divs where symbol_id=p_symbol and ignored;
  -- Eksik kapsam
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, p.date_from, coalesce(p.date_to, last_d), 'eksik kapsam', 'uyarı',
    'S&P üyeliği '||p.date_from||' – '||coalesce(p.date_to::text,'bugün')||', veri '||(select min(date) from daily_bars where symbol_id=p_symbol)||' – '||last_d
  from sp500_periods p where p.symbol_id=p_symbol
    and ((select min(date) from daily_bars where symbol_id=p_symbol) > p.date_from + 30
         or (p.date_to is not null and last_d < p.date_to - 30));
  -- Üyelik tutarlılığı: S&P üyeliği sırasında medyan nominal hacim < $1M ya da barların %20'den fazlası düz → veri yanlış şirkete ait olabilir
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(d.date), max(d.date), 'üyelikle uyuşmuyor', 'şüpheli',
    'S&P üyeliği sırasında medyan nominal hacim $'||round((percentile_cont(0.5) within group (order by d.close*d.volume*coalesce(d.vol_factor,1)*coalesce(d.split_factor,1)))::numeric/1e6,2)||'M, düz bar %'||round(100*avg((d.high=d.low)::int))||' — veri bu şirkete ait görünmüyor'
  from daily_bars d join sp500_periods p on p.symbol_id=d.symbol_id and d.date between p.date_from and coalesce(p.date_to,'2099-01-01')
  where d.symbol_id=p_symbol
  having count(*) > 20 and (percentile_cont(0.5) within group (order by d.close*d.volume*coalesce(d.vol_factor,1)*coalesce(d.split_factor,1)) < 1e6 or avg((d.high=d.low)::int) > 0.2);
  -- Ölü kuyruk: S&P çıkışından sonra seri sonuna kadar her 60 günlük pencerede barların yarıdan fazlası hacimsiz/düz
  insert into dq_flags(symbol_id,date_from,date_to,rule,severity,note)
  select p_symbol, min(date), max(date), 'ölü kuyruk', 'şüpheli', 'Bu tarihten sonra işlem yok denecek kadar az (hacim 0 / düz bar); '||count(*)||' bar kullanılmamalı'
  from (select date, min(case when dead > 0.5 then 1 else 0 end) over (order by date desc rows between unbounded preceding and current row) all_dead
        from (select date, avg(case when coalesce(volume,0)=0 or high=low then 1 else 0 end) over (order by date rows between current row and 59 following) dead
              from daily_bars where symbol_id=p_symbol) w) x
  where all_dead = 1 and date > coalesce((select max(coalesce(date_to,'2099-01-01')) from sp500_periods where symbol_id=p_symbol), '1900-01-01')
  having count(*) >= 20;
  return (select count(*) from dq_flags where symbol_id=p_symbol);
end $function$;
