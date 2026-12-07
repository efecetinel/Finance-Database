CREATE OR REPLACE FUNCTION public.pe_tearn(tr text, dk integer)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
AS $function$
with d as (
 select t.date, coalesce(c.r,0) s, coalesce(c.n,0) n, x.r b
 from pe_td t join pe_idx x on x.tier=tr and x.date=t.date
 left join pe_ctd2n c on c.tier=tr and c.dec=dk and c.date=t.date
 where t.date >= (select min(date) from pe_ctd2n where tier=tr and dec=dk) and t.date <= (select max(date) from pe_ctd2n where tier=tr and dec=dk)),
dd as (select d.*, case when date<'2016-01-01' then 'ana' else 'kontrol' end per,
  exp(sum(ln(1+s)) over (order by date)) es, exp(sum(ln(1+b)) over (order by date)) eb from d),
dm as (select dd.*, es/max(es) over (order by date)-1 dds, eb/max(eb) over (order by date)-1 ddb,
  es/max(es) over (partition by per order by date)-1 pdds, eb/max(eb) over (partition by per order by date)-1 pddb from dd),
m as (select to_char(date,'YYYY-MM') x, (array_agg(es order by date desc))[1] eq, (array_agg(eb order by date desc))[1] beq,
  min(dds) dd, min(ddb) bdd, avg(n) pos from dm group by 1),
k as (select per, count(*) nd, exp(sum(ln(1+s)))^(252.0/count(*))-1 cs, exp(sum(ln(1+b)))^(252.0/count(*))-1 cb,
  avg(s)/nullif(stddev(s),0)*sqrt(252) shs, avg(b)/nullif(stddev(b),0)*sqrt(252) shb, min(pdds) mds, min(pddb) mdb from dm group by per),
ne as (select per, count(*) n from pe_r4n where tier=tr and dec=dk group by per),
tb as (select jsonb_agg(jsonb_build_object('title', case k.per when 'ana' then '2004–2015 (ana dönem)' else '2016–2026 (kontrol dönemi)' end,
  'rows', jsonb_build_array(
    jsonb_build_array('Yıllık getiri', pe_p(k.cb*100), pe_p(k.cs*100)),
    jsonb_build_array('Sharpe', replace(to_char(k.shb,'FM90.00'),'.',','), replace(to_char(k.shs,'FM90.00'),'.',',')),
    jsonb_build_array('Max düşüş', pe_p(k.mdb*100), pe_p(k.mds*100)),
    jsonb_build_array('Olay sayısı', '—', pe_i(ne.n)))) order by k.per) j from k join ne using (per))
select jsonb_build_object(
 'meta', jsonb_build_object('bh', tr||' eşit ağırlıklı', 'sl', case dk when 10 then 'En iyi tepki %10' when 1 then 'En kötü tepki %10' end, 'ctrl', '2016-01', 'tables', (select j from tb)),
 'series', (select jsonb_build_object('x', jsonb_agg(x order by x), 'eq', jsonb_agg(round(eq::numeric,4) order by x), 'beq', jsonb_agg(round(beq::numeric,4) order by x),
   'dd', jsonb_agg(round(dd::numeric,4) order by x), 'bdd', jsonb_agg(round(bdd::numeric,4) order by x), 'pos', jsonb_agg(round(pos::numeric,1) order by x)) from m)) $function$;
