CREATE OR REPLACE FUNCTION public.rank_ms2(p_year integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare rd date; n int;
begin
  -- Mid/small/micro yıllık sıralama (Efe onayı 2026-11-12, düzeltmeler 2026-11-13).
  -- Evren: univ_map (SEC işletme şirketi ↔ EODHD sembolü). rd = mayıs son işlem günü; 1 Temmuz–30 Haziran geçerli.
  -- Hariç: o gün S&P 500 üyesi CIK'ler (sp_cik; isim değişikliği eşleşmeleri 2026-11-13 tamamlandı), LP/MLP, ms_exclude listesi.
  -- Aynı CIK'ten tek sembol: serisi en geç biten, eşitse en yüksek nominal hacim.
  -- Ham fiyat: kapanış × (sonraki, fiyatta görünmeyen split oranları) — EODHD bazı eski serilerde kapanışı sonraki ters split'lere göre düzeltilmiş veriyor.
  -- Nominal hacim (20 gün ort.): kapanış×hacim×vol_factor×split_factor (ham adet × ham fiyat). 2026-11-14: Alpha Vantage ham hacimle 40 örnekte 36 doğru; eski "devir %0,5'e yakın olan" seçimi yanlış adayı seçiyordu. Bu aday günlük devri %100'ü aşarsa (ters split serilerinde EODHD hacmi düzeltilmemiş) kapanış×hacim kullanılır.
  -- Adet sağlaması: günlük devir > %100 → adet ×1000; devir < %0,01 ya da piyasa değeri > $300B → adet ÷1000; sonra devir %0,001–%100 ve piyasa değeri < $300B değilse hisse dışarıda (SEC/EODHD bin kat hataları; meme hisselerde %50 devir gerçek olabilir). Piyasa değeri ≥ $2T dışarıda.
  -- Float sağlaması (2026-11-13): SEC public float ile oran 0,5 altı/20 üstüyse ms_mcap_fix çarpanı (float birim hatasıysa 1, değilse float oranına çekilir).
  -- Piyasa değeri testi (2026-11-14): ms_mcap_set = SEC önceki+sonraki dosya uyumlu adet ya da EODHD ile düzeltilmiş değer; ms_exclude_y = doğrulanamayan hisse-yıllar dışarıda. Micro üst sınırı 300M$ (Efe onayı).
  -- Mid 800 + small 2000: ham fiyat > $5, nominal hacim ≥ 1M$. Micro: sonraki 2000, nominal hacim ≥ 250 bin $.
  select max(date) into rd from daily_bars where symbol_id=50666 and date < make_date(p_year,6,1);
  delete from universe_ms2 where year=p_year;
  with spc as (select distinct c.cik from sp_cik c join sp500_periods p on p.symbol_id=c.symbol_id where c.cik is not null and rd between p.date_from and coalesce(p.date_to,'9999-12-31')),
  cand as (select distinct y.id, m.cik from univ_map m join symbols y on y.code=m.code and y.exchange='US' where m.cik not in (select cik from spc) and btrim(coalesce(y.name,'')) !~* '(\mL\.?P\.?$|\mLP\M|limited partnership)'
     and not exists (select 1 from ms_exclude e where e.symbol_id=y.id)
     and y.code !~ '(-WS|-WT|-W$|-U$|-R$|\.W$|\.U$|\.WS)' and coalesce(y.name,'') !~* '\mwarrants?\M'
     and not exists (select 1 from sp500_periods p where p.symbol_id=y.id and rd between p.date_from and coalesce(p.date_to,'9999-12-31'))),
  px as (select c.id, c.cik,
     b.close * coalesce((select exp(sum(ln(s.factor))) from corp_splits s where s.symbol_id=c.id and s.kind='split' and not s.in_price and s.factor>0 and s.date>rd),1) close,
     x.a adv_a, x.b adv_b,
     (select max(z.date) from daily_bars z where z.symbol_id=c.id) last_d
    from cand c join daily_bars b on b.symbol_id=c.id and b.date=rd
    cross join lateral (select avg(q.close*q.volume) a, avg(q.close*q.volume*coalesce(q.vol_factor,1)*coalesce(q.split_factor,1)) b
                        from (select close, volume, vol_factor, split_factor from daily_bars z where z.symbol_id=c.id and z.date<=rd and z.date>rd-40 order by z.date desc limit 20) q) x),
  one as (select distinct on (cik) * from px order by cik, last_d desc, greatest(adv_a,adv_b) desc nulls last),
  m as (select *, shares_at(id, cik, rd) sh0 from one),
  m0 as (select id, cik, close, last_d,
          case when adv_b/(close*sh0) > 1 and adv_a/(close*sh0) <= 1 then adv_a else coalesce(adv_b, adv_a) end adv, sh0
         from m where sh0>0 and close>0),
  m1 as (select id, cik, close, adv, last_d,
       case when adv > close*sh0 then sh0*1000
            when adv < close*sh0*1e-4 or close*sh0 > 3e11 then sh0/1000
            else sh0 end shares from m0 where adv > 0),
  m1f as (select m1.id, m1.cik, m1.close, m1.adv, m1.last_d, coalesce(ms.mcap/m1.close, m1.shares*coalesce(fx.factor,1)) shares from m1 left join ms_mcap_fix fx on fx.year=p_year and fx.symbol_id=m1.id left join ms_mcap_set ms on ms.year=p_year and ms.symbol_id=m1.id and ms.aktif where not exists (select 1 from ms_exclude_y e where e.year=p_year and e.symbol_id=m1.id)),
  m2 as (select *, close*shares mcap from m1f where adv/(close*shares) between 1e-5 and 1 and close*shares < 3e11),
  ms as (select id, row_number() over (order by mcap desc) rk from m2 where close>5 and adv>=1e6),
  top as (select id, rk from ms where rk<=2800),
  mi as (select id, (select count(*) from top) + row_number() over (order by mcap desc) rk from m2 where adv>=2.5e5 and mcap < 3e8 and id not in (select id from top))
  insert into universe_ms2(year, rank_date, symbol_id, cik, close, shares, mcap, adv, tier, rk)
  select p_year, rd, m2.id, m2.cik, m2.close, m2.shares, m2.mcap, m2.adv,
    case when t.rk is not null and t.rk<=800 then 'mid' when t.rk is not null then 'small' else 'micro' end, coalesce(t.rk, mi.rk)
  from m2 left join top t on t.id=m2.id left join mi on mi.id=m2.id
  where t.id is not null or mi.rk <= (select count(*) from top) + 2000;
  get diagnostics n=row_count; return n;
end $function$;
