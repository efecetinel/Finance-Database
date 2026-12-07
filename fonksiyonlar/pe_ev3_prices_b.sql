CREATE OR REPLACE FUNCTION public.pe_ev3_prices_b()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 create table if not exists pe_ev3x as
 with a as (select a.*, (select date from pe_td where i=a.t0) d0d from pe_ann3b a where not exists (select 1 from pe_ann3 o where o.permaticker=a.permaticker and o.t0=a.t0)),
 b as (select a.*, u.tier from a join us_univ u on u.permaticker=a.permaticker and u.tier in ('micro','small','mid')
   and u.year = case when extract(month from a.d0d)>=6 then extract(year from a.d0d)::int else extract(year from a.d0d)::int-1 end
   and (u.cikis is null or a.d0d <= u.cikis)
   where a.d0d between '2004-09-01' and '2026-07-31'),
 p as (select b.*, (select date from pe_td where i=b.t0-2) dm2, (select date from pe_td where i=b.t0-1) dm1,
   (select date from pe_td where i=b.t0+1) dp1, (select date from pe_td where i=b.t0+61) dp61 from b)
 select p.*,
  (select ticker from sh_tickers2 t where t.permaticker=p.permaticker) ticker,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dm2 order by date desc limit 1) pm2,
  (select close from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dm1 order by date desc limit 1) c_1,
  (select open from sh_sep s where s.permaticker=p.permaticker and s.date=p.d0d) o0,
  (select volume from sh_sep s where s.permaticker=p.permaticker and s.date=p.d0d) v0,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp1 order by date desc limit 1) pp1,
  (select s.closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61 order by date desc limit 1) pp61,
  (select max(s.date) from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61) dlast,
  (select avg(s.volume) from sh_sep s where s.permaticker=p.permaticker and s.date between (select date from pe_td where i=p.t0-20) and p.dm1) v20,
  -- akıl kontrolü: 0. günden önceki 3 günün en yüksek hacmi ve o günün mutlak getirisi
  (select max(s.volume) from sh_sep s where s.permaticker=p.permaticker and s.date between (select date from pe_td where i=p.t0-3) and p.dm1) vpre,
  (select max(s.volume) from sh_sep s where s.permaticker=p.permaticker and s.date between p.dp1 and (select date from pe_td where i=p.t0+3)) vpost
 from p where p.dp61 is not null;
 insert into runner_settings(key,value) values ('pe_ev3_step', 'ev3x '||now()) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
