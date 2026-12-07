CREATE OR REPLACE FUNCTION public.pe_olc_pagen(tr text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
declare tip text; lo int; hi int; n10 int; a10 int; n1 int; a1 int; tear jsonb; ex jsonb; ex2 jsonb; tbls jsonb; lab text := initcap(tr);
begin
 select round((percentile_cont(0.01) within group (order by drift))::numeric*100), round((percentile_cont(0.99) within group (order by drift))::numeric*100),
  count(*) filter (where dec=10), count(*) filter (where dec=10 and dw<>drift), count(*) filter (where dec=1), count(*) filter (where dec=1 and dw<>drift)
 into lo, hi, n10, a10, n1, a1 from pe_r4n where tier=tr;
 tip := 'Her olayın 60 günlük sonucu '||tr||' ortalamasıyla karşılaştırılır. Tüm '||tr||' olayları içinde en üst %1 (ortalamayı +%'||hi||'''den fazla geçen) ve en alt %1 (−%'||abs(lo)||'''den kötü) olaylar çıkarıldı. En iyi %10''dan '||pe_i(a10)||' olay ('||pe_i(n10)||'''de), en kötü %10''dan '||pe_i(a1)||' olay ('||pe_i(n1)||'''de).';
 tear := pe_tear3n(tr);
 with d as (
  select t.date, coalesce(c.r,0) s, coalesce(c2.r,0) s2
  from pe_td t left join pe_ctd2xn c on c.tier=tr and c.dec=10 and c.date=t.date
  left join pe_ctd2xn c2 on c2.tier=tr and c2.dec=1 and c2.date=t.date
  join pe_idx x on x.tier=tr and x.date=t.date
  where t.date >= (select min(date) from pe_ctd2n where tier=tr) and t.date <= (select max(date) from pe_ctd2n where tier=tr)),
 e as (select date, exp(sum(ln(1+s)) over (order by date)) es, exp(sum(ln(1+s2)) over (order by date)) es2 from d),
 m as (select to_char(date,'YYYY-MM') x, (array_agg(es order by date desc))[1] a, (array_agg(es2 order by date desc))[1] b from e group by 1)
 select jsonb_agg(round(a::numeric,4) order by x), jsonb_agg(round(b::numeric,4) order by x) into ex, ex2 from m;
 tear := jsonb_set(jsonb_set(jsonb_set(tear,'{series,eqx}',ex),'{series,eq2x}',ex2),'{meta,xtip}',to_jsonb(tip));
 with x as (select r.*, e.pp61/e.pp1-1 g from pe_r4n r join pe_ev2n e on e.permaticker=r.permaticker and e.ea=r.ea and e.tier=r.tier where r.tier=tr),
 dd as (select dec, avg(ear)*100 e,
   avg(drift) filter (where per='ana')*100 a, avg(drift) filter (where per='kontrol')*100 k,
   avg((g>0)::int) filter (where per='ana')*100 wa, avg((g>0)::int) filter (where per='kontrol')*100 wk,
   avg(drift) filter (where per='ana' and dw=drift)*100 ax, avg(drift) filter (where per='kontrol' and dw=drift)*100 kx from x group by dec),
 yy as (select extract(year from d0d)::int y, count(*) n, avg((g>0)::int)*100 w, avg((drift>0)::int)*100 o from x where dec=10 group by 1)
 select jsonb_build_array(
  jsonb_build_object('title','Açıklama tepkisine göre 10 dilim (en iyiden en kötüye)',
   'head', jsonb_build_array(jsonb_build_array('',1), jsonb_build_array('Açıklama tepkisi',1), jsonb_build_array('Sonraki 60 gün, '||tr||' ortalamasına göre',2), jsonb_build_array('60 günde yükselen (win rate)',2), jsonb_build_array('Uç değerlerden arındırılmış',2,tip)),
   'cols', jsonb_build_array('Dilim','−1. → +1. gün kapanışı','2004–2015','2016–2026','2004–2015','2016–2026','2004–2015','2016–2026'),
   'split', 6,
   'rows', (select jsonb_agg(jsonb_build_array(case dec when 1 then '1 (en kötü)' when 10 then '10 (en iyi)' else dec::text end, pe_p(e), pe_p(a), pe_p(k), '%'||round(wa)::int, '%'||round(wk)::int, pe_p(ax), pe_p(kx)) order by dec desc) from dd)),
  jsonb_build_object('title','En iyi %10: yıllara göre win rate',
   'cols', jsonb_build_array('Yıl','Olay','60 günde yükselen',lab||' ortalamasını geçen'),
   'rows', (select jsonb_agg(jsonb_build_array(case y when 2004 then '2004 (Eyl–Ara)' when 2026 then '2026 (Oca–Tem)' else y::text end, pe_i(n), '%'||round(w)::int, '%'||round(o)::int) order by y) from yy)))
 into tbls;
 return jsonb_build_object(
  'ozet', 'Bilanço açıklamasına en güçlü ve en zayıf tepki veren %10''luk '||tr||' hisseleri 60 gün tutuyoruz. '||lab||' ortalamasıyla karşılaştırıyoruz.',
  'tear', tear,
  'yontem', jsonb_build_array(
    jsonb_build_array('Evren','ABD '||tr||' cap: her yıl mayıs sonunda piyasa değerine göre sıralanan '||tr||' grubu (S&P 500 hariç). Açıklama günü grupta olan hisseler.'),
    jsonb_build_array('Olay','Çeyrek bilanço açıklaması (SEC 8-K, madde 2.02). 8-K bulunmayan çeyrekler dışarıda.'),
    jsonb_build_array('0. gün','Piyasanın haberi ilk gördüğü işlem günü. 8-K saati 16:00 (New York) ve sonrasıysa ertesi işlem günü. Saati olmayan %2 olayda iki günden adet hacmi yüksek olan.'),
    jsonb_build_array('Tepki','−1. günden +1. güne 3 günlük hisse getirisi, eksi '||tr||' ortalaması.'),
    jsonb_build_array('Sıralama','Her çeyrek olaylar tepkiye göre 10 dilime ayrılır. En iyi %10 = en büyük tepki.'),
    jsonb_build_array('Portföy','En iyi %10 ve en kötü %10 ayrı portföy. Her hisse +1. gün kapanışında eşit tutarla alınır, 60 işlem günü tutulur. Sonra ağırlıklara dokunulmaz.'),
    jsonb_build_array('Benchmark',lab||' hisselerinin eşit ağırlıklı ortalaması (her gün). Sağlama: tüm bilançolar aynı yöntemle tutulunca getiri benchmark''la aynı çıkıyor.'),
    jsonb_build_array('Borsadan çıkan','Son fiyatına kadar sayılır.'),
    jsonb_build_array('Dönem','Eyl 2004 – Eki 2026. Ana dönem 2004–2015, kontrol 2016–2026.'),
    jsonb_build_array('Maliyet','Yok.'),
    jsonb_build_array('Veri','Sharadar fiyat ve açıklama tarihleri; SEC 8-K saatleri.'),
    jsonb_build_array('Uç değerlerden arındırılmış','60 günlük sonucu en üst ve en alt %1''de olan olaylar çıkarılınca aynı portföy.')),
  'tables', tbls);
end $function$;
