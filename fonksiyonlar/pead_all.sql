CREATE OR REPLACE FUNCTION public.pead_all()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 -- 1) eksik EPS / beklenti
 update pead_ev p set eps_actual=coalesce(p.eps_actual,a.eps_actual), eps_estimate=coalesce(p.eps_estimate,a.eps_estimate)
 from av_eps a where a.symbol_id=p.symbol_id and abs(a.report_date-p.report_date)<=3 and (p.eps_actual is null or p.eps_estimate is null);
 -- 2) saat eksikse AV'den
 update pead_ev p set base = case when a.report_time='post-market' then p.report_date+1 else p.report_date end, src='av'
 from av_eps a where p.src='tarih' and a.symbol_id=p.symbol_id and a.report_date=p.report_date and a.report_time in ('pre-market','post-market');
 -- 3) EODHD'de hiç olmayan hisseler için AV olayları
 insert into pead_ev(year,tier,symbol_id,cik,period,report_date,timing,eps_actual,eps_estimate,base,src)
 select u.year,u.tier,u.symbol_id,u.cik,a.period,a.report_date,a.report_time,a.eps_actual,a.eps_estimate,
   case when a.report_time='post-market' then a.report_date+1 else a.report_date end, case when a.report_time in ('pre-market','post-market') then 'av' else 'tarih' end
 from universe_ms2 u join av_eps a on a.symbol_id=u.symbol_id
   and a.report_date between make_date(u.year,7,1) and least(coalesce(u.cikis,'9999-01-01'::date), make_date(u.year+1,6,30))
 where u.symbol_id in (select symbol_id from av_eps_q where grp='bos')
   and not exists (select 1 from ms_exclude_y e where e.year=u.year and e.symbol_id=u.symbol_id)
   and not exists (select 1 from pead_ev p where p.symbol_id=a.symbol_id and p.period=a.period);
 -- 4) fiyat pencereleri
 create table pead_px2 as
 select p.id, p.tier, p.base, x.ds, x.px, x.raw
 from pead_ev p cross join lateral (
   select array_agg(d.date order by d.date) ds, array_agg(d.adj_close order by d.date) px, array_agg(d.close order by d.date) raw
   from daily_bars d where d.symbol_id=p.symbol_id and d.date between p.base-10 and p.base+100 and d.adj_close>0) x;
 -- 5) grup endeksi
 create table pead_bidx as select tier, date, exp(sum(ln(1+r)) over (partition by tier order by date)) idx from pead_bench;
 create index on pead_bidx(tier,date);
 -- 6) olay başına tepki + 60 günlük kayma
 create table pead_car as
 with e as (
   select x.*, (select min(i) from generate_subscripts(x.ds,1) i where x.ds[i]>=x.base) i0 from pead_px2 x where x.ds is not null),
 e2 as (select e.*, p.eps_actual, p.eps_estimate, p.src from e join pead_ev p on p.id=e.id where e.i0>=3 and e.i0+1<=array_length(e.ds,1)),
 k as (
   select e2.id, e2.tier, e2.ds[e2.i0] d0, e2.eps_actual, e2.eps_estimate, e2.raw[e2.i0-1] p_1, e2.src,
     e2.px[e2.i0+1]/e2.px[e2.i0-2]-1 - (b1.idx/bm2.idx-1) ear,
     g.k, e2.px[e2.i0+1+g.k]/e2.px[e2.i0+1]-1 - (bk.idx/b1.idx-1) car
   from e2
   join pead_bidx bm2 on bm2.tier=e2.tier and bm2.date=e2.ds[e2.i0-2]
   join pead_bidx b1 on b1.tier=e2.tier and b1.date=e2.ds[e2.i0+1]
   cross join lateral generate_series(1, least(59, array_length(e2.ds,1)-e2.i0-1)) g(k)
   join pead_bidx bk on bk.tier=e2.tier and bk.date=e2.ds[e2.i0+1+g.k])
 select id, tier, d0, eps_actual, eps_estimate, p_1, src, ear, array_agg(car order by k) car from k group by 1,2,3,4,5,6,7,8;
 insert into runner_settings(key,value,updated_at) values('pead_all_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
 perform cron.unschedule('av-eps');
end $function$;
