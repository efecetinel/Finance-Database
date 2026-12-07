CREATE OR REPLACE FUNCTION public.pe_set_pagen(sn text, tr text, sl text, sl2 text, vhead text, vcol text, ozet text, yontem jsonb, vfmt text DEFAULT 'p'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
declare tip text; lo int; hi int; n10 int; a10 int; n1 int; a1 int; tear jsonb; tbls jsonb; lab text := initcap(tr);
begin
 select round((percentile_cont(0.01) within group (order by drift))::numeric*100), round((percentile_cont(0.99) within group (order by drift))::numeric*100) into lo, hi from pe_r4n where tier=tr;
 select count(*) filter (where dec=10), count(*) filter (where dec=10 and dw<>drift), count(*) filter (where dec=1), count(*) filter (where dec=1 and dw<>drift) into n10, a10, n1, a1 from pe_setn where sname=sn and tier=tr;
 tip := 'Her olayın 60 günlük sonucu '||tr||' ortalamasıyla karşılaştırılır. Tüm '||tr||' olayları içinde en üst %1 (ortalamayı +%'||hi||'''den fazla geçen) ve en alt %1 (−%'||abs(lo)||'''den kötü) olaylar çıkarıldı. '||sl||': '||pe_i(a10)||' olay ('||pe_i(n10)||'''de); '||sl2||': '||pe_i(a1)||' olay ('||pe_i(n1)||'''de).';
 with d as (
  select t.date, x.r b,
   coalesce((select r from pe_set_ctn c where c.sname=sn and c.tier=tr and c.dec=10 and not c.arin and c.date=t.date),0) s,
   coalesce((select r from pe_set_ctn c where c.sname=sn and c.tier=tr and c.dec=1 and not c.arin and c.date=t.date),0) s2,
   coalesce((select r from pe_set_ctn c where c.sname=sn and c.tier=tr and c.dec=10 and c.arin and c.date=t.date),0) sx,
   coalesce((select r from pe_set_ctn c where c.sname=sn and c.tier=tr and c.dec=1 and c.arin and c.date=t.date),0) s2x
  from pe_td t join pe_idx x on x.tier=tr and x.date=t.date
  where t.date >= (select min(date) from pe_set_ctn where sname=sn and tier=tr) and t.date <= (select max(date) from pe_set_ctn where sname=sn and tier=tr)),
 dd as (select d.*, case when date<'2016-01-01' then 'ana' else 'kontrol' end per,
   exp(sum(ln(1+s)) over (order by date)) es, exp(sum(ln(1+s2)) over (order by date)) es2, exp(sum(ln(1+b)) over (order by date)) eb,
   exp(sum(ln(1+sx)) over (order by date)) esx, exp(sum(ln(1+s2x)) over (order by date)) es2x from d),
 dm as (select dd.*, es/max(es) over (order by date)-1 dds, eb/max(eb) over (order by date)-1 ddb,
   es/max(es) over (partition by per order by date)-1 pdds, es2/max(es2) over (partition by per order by date)-1 pdds2, eb/max(eb) over (partition by per order by date)-1 pddb from dd),
 m as (select to_char(date,'YYYY-MM') x, (array_agg(es order by date desc))[1] eq, (array_agg(es2 order by date desc))[1] eq2, (array_agg(eb order by date desc))[1] beq,
   (array_agg(esx order by date desc))[1] eqx, (array_agg(es2x order by date desc))[1] eq2x, min(dds) dd, min(ddb) bdd from dm group by 1),
 k as (select per, exp(sum(ln(1+s)))^(252.0/count(*))-1 cs, exp(sum(ln(1+s2)))^(252.0/count(*))-1 cs2, exp(sum(ln(1+b)))^(252.0/count(*))-1 cb,
   avg(s)/nullif(stddev(s),0)*sqrt(252) shs, avg(s2)/nullif(stddev(s2),0)*sqrt(252) shs2, avg(b)/nullif(stddev(b),0)*sqrt(252) shb,
   min(pdds) mds, min(pdds2) mds2, min(pddb) mdb from dm group by per)
 select jsonb_build_object(
  'meta', jsonb_build_object('bh', tr||' ortalaması', 'sl', sl, 'sl2', sl2, 'ctrl', '2016-01', 'xtip', tip,
    'tables', (select jsonb_agg(jsonb_build_object('title', case k.per when 'ana' then '2004–2015 (ana dönem)' else '2016–2026 (kontrol dönemi)' end,
      'rows', jsonb_build_array(
        jsonb_build_array('Yıllık getiri', pe_p(k.cb*100), pe_p(k.cs*100), pe_p(k.cs2*100)),
        jsonb_build_array('Sharpe', replace(replace(to_char(k.shb,'FM90.00'),'.',','),'-','−'), replace(replace(to_char(k.shs,'FM90.00'),'.',','),'-','−'), replace(replace(to_char(k.shs2,'FM90.00'),'.',','),'-','−')),
        jsonb_build_array('Max düşüş', pe_p(k.mdb*100), pe_p(k.mds*100), pe_p(k.mds2*100)))) order by k.per) from k)),
  'series', (select jsonb_build_object('x', jsonb_agg(x order by x), 'eq', jsonb_agg(round(eq::numeric,4) order by x), 'eq2', jsonb_agg(round(eq2::numeric,4) order by x),
    'beq', jsonb_agg(round(beq::numeric,4) order by x), 'eqx', jsonb_agg(round(eqx::numeric,4) order by x), 'eq2x', jsonb_agg(round(eq2x::numeric,4) order by x),
    'dd', jsonb_agg(round(dd::numeric,4) order by x), 'bdd', jsonb_agg(round(bdd::numeric,4) order by x), 'pos', jsonb_agg(0) ) from m))
 into tear;
 with dd as (select dec, percentile_cont(0.5) within group (order by v) vm,
   avg(drift) filter (where per='ana')*100 a, avg(drift) filter (where per='kontrol')*100 k,
   avg((g>0)::int) filter (where per='ana')*100 wa, avg((g>0)::int) filter (where per='kontrol')*100 wk,
   avg(drift) filter (where per='ana' and dw=drift)*100 ax, avg(drift) filter (where per='kontrol' and dw=drift)*100 kx from pe_setn where sname=sn and tier=tr group by dec),
 yy as (select extract(year from d0d)::int y, count(*) n, avg((g>0)::int)*100 w, avg((drift>0)::int)*100 o from pe_setn where sname=sn and tier=tr and dec=10 group by 1)
 select jsonb_build_array(
  jsonb_build_object('title','Dilimler (en büyükten en küçüğe)',
   'head', jsonb_build_array(jsonb_build_array('',1), jsonb_build_array(vhead,1), jsonb_build_array('Sonraki 60 gün, '||tr||' ortalamasına göre',2), jsonb_build_array('60 günde yükselen (win rate)',2), jsonb_build_array('Uç değerlerden arındırılmış',2,tip)),
   'cols', jsonb_build_array('Dilim',vcol,'2004–2015','2016–2026','2004–2015','2016–2026','2004–2015','2016–2026'),
   'split', 6,
   'rows', (select jsonb_agg(jsonb_build_array(case dec when 1 then '1 (en küçük)' when 10 then '10 (en büyük)' else dec::text end,
      case when vfmt='x' then replace(to_char(round(vm::numeric,2),'FM9990.00'),'.',',')||'x' else pe_p(vm*100) end,
      pe_p(a), pe_p(k), '%'||round(wa)::int, '%'||round(wk)::int, pe_p(ax), pe_p(kx)) order by dec desc) from dd)),
  jsonb_build_object('title', sl||': yıllara göre win rate',
   'cols', jsonb_build_array('Yıl','Olay','60 günde yükselen',lab||' ortalamasını geçen'),
   'rows', (select jsonb_agg(jsonb_build_array(case y when 2004 then '2004 (Eyl–Ara)' when 2026 then '2026 (Oca–Tem)' else y::text end, pe_i(n), '%'||round(w)::int, '%'||round(o)::int) order by y) from yy)))
 into tbls;
 return jsonb_build_object('ozet', ozet, 'tear', tear, 'yontem', yontem, 'tables', tbls);
end $function$;
