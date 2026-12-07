CREATE OR REPLACE FUNCTION public.pe_ev2_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 -- 0. gün (20 Kasım düzeltmesi): SEC 8-K kabul saati (UTC) New York saatine çevrilir; 16:00 ve sonrası -> ertesi gün; işlem günü değilse sonraki ilk işlem günü.
 -- Kabul saati yoksa yedek: 8-K tarihinden sonraki ilk işlem günü ve ertesi gün arasından adet hacmi yüksek olan.
 create table if not exists pe_t0 as
 with e as (
   select distinct on (q.permaticker, q.ea, u.tier) q.permaticker, q.ticker, q.calendardate, q.ea, u.tier, t.cik
   from pe_q q join us_univ u on u.permaticker=q.permaticker and u.tier<>'sp500'
     and u.year = case when extract(month from q.ea)>=6 then extract(year from q.ea)::int else extract(year from q.ea)::int-1 end
   left join sh_tickers2 t on t.permaticker=q.permaticker
   where q.ea between '2004-09-01' and '2026-07-31' and (u.cikis is null or q.ea <= u.cikis)
   order by q.permaticker, q.ea, u.tier, q.calendardate),
 a as (select e.*, (select min(k.accept_raw::timestamptz) from pe_8k k where k.cik=e.cik and k.filing_date=e.ea) acc from e),
 b as (select a.*, (a.acc at time zone 'America/New_York') et from a),
 c as (select b.*, case when b.et is null then null when b.et::time >= '16:00' then b.et::date+1 else b.et::date end d0 from b),
 d as (select c.*, (select min(i) from pe_td where date >= coalesce(c.d0, c.ea)) ta from c)
 select d.*,
   case when d.d0 is not null then d.ta
        else (select case when coalesce(v1.volume,0) >= coalesce(v0.volume,0) and v1.volume is not null then d.ta+1 else d.ta end
              from pe_td x0 join pe_td x1 on x1.i=x0.i+1
              left join sh_sep v0 on v0.permaticker=d.permaticker and v0.date=x0.date
              left join sh_sep v1 on v1.permaticker=d.permaticker and v1.date=x1.date
              where x0.i=d.ta) end t0,
   case when d.d0 is not null then 'sec_saat' else 'hacim' end t0_kaynak
 from d where d.ta is not null;
 create table if not exists pe_ev2 as
 with p as (select t.*, (select date from pe_td where i=t.t0-2) dm2, (select date from pe_td where i=t.t0-1) dm1, (select date from pe_td where i=t.t0) d0d,
   (select date from pe_td where i=t.t0+1) dp1, (select date from pe_td where i=t.t0+61) dp61 from pe_t0 t where t.t0 is not null)
 select p.*,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dm2 order by date desc limit 1) pm2,
  (select close from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dm1 order by date desc limit 1) c_1,
  (select open from sh_sep s where s.permaticker=p.permaticker and s.date=p.d0d) o0,
  (select volume from sh_sep s where s.permaticker=p.permaticker and s.date=p.d0d) v0,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp1 order by date desc limit 1) pp1,
  (select s.closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61 order by date desc limit 1) pp61,
  (select max(s.date) from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61) dlast,
  (select avg(s.volume) from sh_sep s where s.permaticker=p.permaticker and s.date between (select date from pe_td where i=p.t0-20) and p.dm1) v20,
  (select avg(s.volume*s.close) from sh_sep s where s.permaticker=p.permaticker and s.date between (select date from pe_td where i=p.t0-20) and p.dm1) dv20
 from p where p.dp61 is not null;
 insert into runner_settings(key,value) values ('pe_ev2_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
