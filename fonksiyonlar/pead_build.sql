CREATE OR REPLACE FUNCTION public.pead_build()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 drop table if exists pead_bench;
 create table pead_bench as
 with u as (select year,tier,symbol_id, make_date(year,7,1) d0, least(coalesce(cikis,'9999-01-01'::date), make_date(year+1,6,30)) d1 from universe_ms2 u
   where not exists (select 1 from ms_exclude_y e where e.year=u.year and e.symbol_id=u.symbol_id)),
 b as (select u.tier, d.date, d.adj_close/lag(d.adj_close) over (partition by u.year,u.symbol_id order by d.date) - 1 r
   from u join daily_bars d on d.symbol_id=u.symbol_id and d.date between u.d0 - 7 and u.d1 where d.adj_close>0)
 select tier, date, avg(r) r, count(*) n from b where r is not null and r between -0.9 and 5 group by 1,2;
 create index on pead_bench(tier,date);
 drop table if exists pead_px;
 create table pead_px as
 select p.ctid::text eid, p.tier, p.symbol_id, p.base, x.ds, x.px, x.raw
 from pead_ev p cross join lateral (
   select array_agg(d.date order by d.date) ds, array_agg(d.adj_close order by d.date) px, array_agg(d.close order by d.date) raw
   from daily_bars d where d.symbol_id=p.symbol_id and d.date between p.base-10 and p.base+100 and d.adj_close>0) x;
 insert into runner_settings(key,value,updated_at) values('pead_build_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
