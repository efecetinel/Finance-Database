CREATE OR REPLACE FUNCTION public.pead_a()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 update pead_ev p set eps_actual=coalesce(p.eps_actual,a.eps_actual), eps_estimate=coalesce(p.eps_estimate,a.eps_estimate)
 from av_eps a where a.symbol_id=p.symbol_id and abs(a.report_date-p.report_date)<=3 and (p.eps_actual is null or p.eps_estimate is null);
 update pead_ev p set base = case when a.report_time='post-market' then p.report_date+1 else p.report_date end, src='av'
 from av_eps a where p.src='tarih' and a.symbol_id=p.symbol_id and a.report_date=p.report_date and a.report_time in ('pre-market','post-market');
 insert into pead_ev(year,tier,symbol_id,cik,period,report_date,timing,eps_actual,eps_estimate,base,src)
 select u.year,u.tier,u.symbol_id,u.cik,a.period,a.report_date,a.report_time,a.eps_actual,a.eps_estimate,
   case when a.report_time='post-market' then a.report_date+1 else a.report_date end, case when a.report_time in ('pre-market','post-market') then 'av' else 'tarih' end
 from universe_ms2 u join av_eps a on a.symbol_id=u.symbol_id
   and a.report_date between make_date(u.year,7,1) and least(coalesce(u.cikis,'9999-01-01'::date), make_date(u.year+1,6,30))
 where u.symbol_id in (select symbol_id from av_eps_q where grp='bos')
   and not exists (select 1 from ms_exclude_y e where e.year=u.year and e.symbol_id=u.symbol_id)
   and not exists (select 1 from pead_ev p where p.symbol_id=a.symbol_id and p.period=a.period);
 create table pead_px2 as
 select p.id, p.tier, p.base, x.ds, x.px, x.raw
 from pead_ev p cross join lateral (
   select array_agg(d.date order by d.date) ds, array_agg(d.adj_close order by d.date) px, array_agg(d.close order by d.date) raw
   from daily_bars d where d.symbol_id=p.symbol_id and d.date between p.base-10 and p.base+100 and d.adj_close>0) x;
 create table pead_bidx as select tier, date, exp(sum(ln(1+r)) over (partition by tier order by date)) idx from pead_bench;
 create unique index on pead_bidx(tier,date);
 create table pead_car(id bigint primary key, tier text, d0 date, eps_actual float8, eps_estimate float8, p_1 float8, src text, ear float8, car float8[]);
 insert into runner_settings(key,value,updated_at) values('pead_a_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
