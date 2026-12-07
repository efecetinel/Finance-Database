CREATE OR REPLACE FUNCTION public.pe_page3(mm text, vlab text, k text, nt text, tr text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
AS $function$
with tl(tier,lab,o) as (values ('micro','Micro',1),('small','Small',2)),
pl(per,lab) as (values ('ana','2004–2015'),('kontrol','2016–2026')),
src as (select * from pe_m1 where m=mm and tier=tr),
q as (select tier, per, qtr, avg(dw) filter (where dec=10) l, avg(dw) filter (where dec=1) s, avg(dw) a,
  percentile_cont(0.5) within group (order by drift) filter (where dec=10) md10 from src group by 1,2,3),
st as (select tier, per, count(*) nq, avg(l)*100 l, pe_nwt(array_agg(l order by qtr)) tl_, avg(md10)*100 md, avg(l-s)*100 f, pe_nwt(array_agg(l-s order by qtr)) tf,
  avg(a)*100 a, pe_nwt(array_agg(a order by qtr)) ta, avg((l>0)::int)*100 pz from q group by 1,2),
nn as (select tier, per, count(*) n, count(*) filter (where dec=10) n10 from src group by 1,2),
t1 as (select jsonb_build_object('section','Özet','title','En üst dilim (10) ve fark: +2…+61. gün grup üstü getiri (kırpılmış, çeyrek ortalaması)',
  'cols',jsonb_build_array('Grup','Dönem','Tüm olaylar','t','En üst dilim','t','En üst dilim medyan','En üst − en alt','t','En üst dilimin grubu geçtiği çeyrek','Olay (en üst dilim)'),
  'rows',jsonb_agg(jsonb_build_array(tl.lab, pl.lab, pe_p(a), pe_n(ta), pe_p(l), pe_n(tl_), pe_p(md), pe_p(f), pe_n(tf), '%'||round(pz)::int, pe_i(nn.n10)) order by tl.o, st.per)) j
  from st join tl using (tier) join pl using (per) join nn using (tier,per)),
dd as (select tier, per, dec, count(*) n, min(v) vmin, max(v) vmax, percentile_cont(0.5) within group (order by v) vmed, avg(drift)*100 r, avg(dw)*100 w,
  percentile_cont(0.5) within group (order by drift)*100 m, avg((drift>0)::int)*100 pz from src group by 1,2,3),
t2 as (select tl.o, pl.per, jsonb_build_object('section',tl.lab,'title',vlab||' dilimleri, '||pl.lab,
  'cols',jsonb_build_array('Dilim',vlab||' (medyan)','Aralık','60 gün ortalama','60 gün kırpılmış','60 gün medyan','60 günde grubu geçen','Olay'),
  'rows',jsonb_agg(jsonb_build_array(case dec when 1 then '1 (en küçük)' when 10 then '10 (en büyük)' else dec::text end, pe_vfmt(vmed,k), pe_vfmt(vmin,k)||' – '||pe_vfmt(vmax,k), pe_p(r), pe_p(w), pe_p(m), '%'||round(pz)::int, pe_i(n)) order by dec)) j
  from dd join tl using (tier) join pl using (per) group by tl.o, tl.lab, pl.per, pl.lab),
yy as (select tier, extract(year from qtr)::int yr, avg(l)*100 l, avg(s)*100 s, avg(l-s)*100 f from q group by 1,2),
yn as (select tier, extract(year from qtr)::int yr, count(*) filter (where dec=10) n from src group by 1,2),
t3 as (select tl.o, jsonb_build_object('section',tl.lab,'title','Yıllara göre (kırpılmış, 60 gün)',
  'cols',jsonb_build_array('Yıl','En üst dilim','En alt dilim','En üst − en alt','Olay (en üst dilim)'),
  'rows',jsonb_agg(jsonb_build_array(case yy.yr when 2004 then '2004 (Eyl–Ara)' when 2026 then '2026 (Oca–Tem)' else yy.yr::text end, pe_p(l), pe_p(s), pe_p(f), pe_i(yn.n)) order by yy.yr)) j
  from yy join tl using (tier) join yn using (tier,yr) group by tl.o, tl.lab),
cs as (select jsonb_build_object('title','En üst dilim, 60 gün grup üstü getiri, kümülatif (kırpılmış)','note','Her çeyreğin sonucu üst üste toplanır; yükselen çizgi = en üst dilim grubu sürekli geçiyor.',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(to_char(qtr,'YYYY "Ç"Q') order by qtr),'y',jsonb_agg(round((cl*100)::numeric,1) order by qtr)) c
  from (select tier, qtr, sum(l) over (partition by tier order by qtr) cl from q) z join tl using (tier) group by tl.o, tl.lab) zz),
cy as (select jsonb_build_object('title','Yıllara göre en üst dilim (60 gün, kırpılmış)',
  'charts',jsonb_agg(c order by o)) j from (select tl.o, jsonb_build_object('title',tl.lab,'x',jsonb_agg(yr::text order by yr),'y',jsonb_agg(round(l::numeric,1) order by yr)) c from yy join tl using (tier) group by tl.o, tl.lab) z)
select jsonb_build_object('note', nt||' Dilimler her çeyrek ve her grupta ayrı (10 dilim). 60 gün = +2…+61. gün hisse getirisi eksi aynı grubun eşit ağırlıklı getirisi; listeden çıkan hisse son fiyatına kadar sayılır. Kırpılmış = uç %1/%99 değerler sınıra çekilir. t = çeyrek sonuçları üzerinden Newey-West (1 gecikme). Açıklama tarihi = 8-K (Item 2.02); 0. gün = bu tarihten sonraki ilk işlem günü. Eyl 2004 – Tem 2026. İşlem maliyeti yok.',
 'tables',(select jsonb_agg(j order by kk) from (select 1 kk, j from t1 union all select 10*o + case per when 'ana' then 1 else 2 end, j from t2 union all select 10*o+3, j from t3) u),
 'chartSets', jsonb_build_array((select j from cs),(select j from cy))) $function$;
