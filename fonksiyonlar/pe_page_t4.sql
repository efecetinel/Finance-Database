CREATE OR REPLACE FUNCTION public.pe_page_t4(tr text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
AS $function$
with tl as (select * from (values ('micro','Micro',1),('small','Small',2),('mid','Mid',3)) z(tier,lab,o) where tier=tr),
pl(per,lab) as (values ('ana','2004–2015'),('kontrol','2016–2026')),
st as (select tier, per, count(*) nq, avg(s_raw)*100 r, pe_nwt(array_agg(s_raw order by qtr)) tr, avg(s_w)*100 w, pe_nwt(array_agg(s_w order by qtr)) tw,
  avg(s_md)*100 m, pe_nwt(array_agg(s_md order by qtr)) tm, avg((s_w>0)::int)*100 pz,
  avg(l_w)*100 l, pe_nwt(array_agg(l_w order by qtr)) tl_, avg(sh_w)*100 s, pe_nwt(array_agg(sh_w order by qtr)) ts
  from pe_qs4 group by 1,2),
nn as (select tier, per, count(*) n from pe_r4 group by 1,2),
t1 as (select jsonb_build_object('section','Özet','title','En iyi − en kötü dilim farkı (+2…+61. gün, grup üstü getiri, çeyrek ortalaması)',
  'cols',jsonb_build_array('Grup','Dönem','Ortalama','t','Kırpılmış ortalama','t','Medyan','t','Farkın pozitif olduğu çeyrek','Olay'),
  'rows',jsonb_agg(jsonb_build_array(tl.lab, pl.lab, pe_p(r), pe_n(tr), pe_p(w), pe_n(tw), pe_p(m), pe_n(tm), '%'||round(pz)::int, pe_i(nn.n)) order by tl.o, st.per)) j
  from st join tl using (tier) join pl using (per) join nn using (tier,per)),
t2 as (select jsonb_build_object('section','Özet','title','Uzun ve kısa taraf ayrı ayrı (kırpılmış ortalama, grup üstü)',
  'cols',jsonb_build_array('Grup','Dönem','En iyi tepki dilimi (al)','t','En kötü tepki dilimi (açığa sat)','t'),
  'rows',jsonb_agg(jsonb_build_array(tl.lab, pl.lab, pe_p(l), pe_n(tl_), pe_p(s), pe_n(ts)) order by tl.o, st.per)) j
  from st join tl using (tier) join pl using (per)),
dd as (select tier, per, dec, count(*) n, avg(ear)*100 e, avg(drift)*100 r, avg(dw)*100 w, percentile_cont(0.5) within group (order by drift)*100 m, avg((drift>0)::int)*100 pz from pe_r4 group by 1,2,3),
t3 as (select tl.o, pl.per, jsonb_build_object('section',tl.lab,'title','Açıklama tepkisine göre dilimler, '||pl.lab,
  'cols',jsonb_build_array('Dilim','Açıklama tepkisi (−1…+1 gün)','60 gün ortalama','60 gün kırpılmış','60 gün medyan','60 günde grubu geçen','Olay'),
  'rows',jsonb_agg(jsonb_build_array(case dec when 1 then '1 (en kötü)' when 10 then '10 (en iyi)' else dec::text end, pe_p(e), pe_p(r), pe_p(w), pe_p(m), '%'||round(pz)::int, pe_i(n)) order by dec)) j
  from dd join tl using (tier) join pl using (per) group by tl.o, tl.lab, pl.per, pl.lab),
yy as (select tier, extract(year from qtr)::int yr, avg(s_w)*100 s, avg(l_w)*100 l, avg(sh_w)*100 sh from pe_qs4 group by 1,2),
yn as (select tier, extract(year from ea)::int yr, count(*) n from pe_r4 group by 1,2),
t4 as (select tl.o, jsonb_build_object('section',tl.lab,'title','Yıllara göre (kırpılmış, 60 gün)',
  'cols',jsonb_build_array('Yıl','En iyi − en kötü','En iyi dilim','En kötü dilim','Olay'),
  'rows',jsonb_agg(jsonb_build_array(case yy.yr when 2004 then '2004 (Eyl–Ara)' when 2026 then '2026 (Oca–Tem)' else yy.yr::text end, pe_p(s), pe_p(l), pe_p(sh), pe_i(yn.n)) order by yy.yr)) j
  from yy join tl using (tier) join yn using (tier,yr) group by tl.o, tl.lab),
cs as (select jsonb_build_object('title','En iyi − en kötü dilim, 60 gün, kümülatif (kırpılmış)','note','Her çeyreğin farkı üst üste toplanır; yükselen çizgi = fark kalıcı.',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(to_char(qtr,'YYYY "Ç"Q') order by qtr),'y',jsonb_agg(round((sum_w*100)::numeric,1) order by qtr)) c
  from (select tier, qtr, sum(s_w) over (partition by tier order by qtr) sum_w from pe_qs4) q join tl using (tier) group by tl.o, tl.lab) z),
cy as (select jsonb_build_object('title','Yıllara göre fark (en iyi − en kötü, 60 gün, kırpılmış)',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(yr::text order by yr),'y',jsonb_agg(round(s::numeric,1) order by yr)) c from yy join tl using (tier) group by tl.o, tl.lab) z)
select jsonb_build_object(
 'note','Eyl 2004 – Tem 2026 açıklamaları. 0. gün = piyasanın haberi ilk gördüğü işlem günü (SEC 8-K saati 16:00 sonrasıysa ertesi gün); 8-K tarihi olmayan çeyrekler dışarıda. Açıklama tepkisi = −1…+1 gün hisse getirisi eksi aynı grubun eşit ağırlıklı getirisi. Dilimler her çeyrek, her grupta ayrı (10 dilim). 60 gün = +2…+61. gün hisse getirisi eksi grup eşit ağırlıklı getirisi; listeden çıkan hisse son fiyatına kadar sayılır. Kırpılmış = uç %1/%99 değerler sınıra çekilir. t = çeyrek farkları üzerinden Newey-West (1 gecikme). İşlem maliyeti yok.',
 'tables', (select jsonb_agg(j order by k) from (
   select 1 k, j from t1 union all select 2, j from t2
   union all select 10*o + case per when 'ana' then 1 else 2 end, j from t3
   union all select 10*o+3, j from t4) u),
 'chartSets', jsonb_build_array((select j from cs),(select j from cy))) $function$;
