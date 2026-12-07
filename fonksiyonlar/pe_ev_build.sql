CREATE OR REPLACE FUNCTION public.pe_ev_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 drop table if exists pe_td; drop table if exists pe_ci; drop table if exists pe_ev;
 create table pe_td as select date, (row_number() over (order by date))::int i from (select distinct date from pe_idx where tier='mid') z;
 create unique index on pe_td(i); create unique index on pe_td(date);
 create table pe_ci as select x.tier, t.i, t.date, exp(sum(ln(1+x.r)) over (partition by x.tier order by t.i)) ci from pe_idx x join pe_td t using (date);
 create unique index on pe_ci(tier, i);
 create table pe_ev as
 with e as (select q.permaticker, q.ticker, q.calendardate, q.ea, u.tier from pe_q q join us_univ u on u.permaticker=q.permaticker and u.tier<>'sp500'
   and u.year = case when extract(month from q.ea)>=6 then extract(year from q.ea)::int else extract(year from q.ea)::int-1 end
   where q.ea between '2004-09-01' and '2026-07-31' and (u.cikis is null or q.ea <= u.cikis)),
 d as (select e.*, (select min(i) from pe_td where date >= e.ea) t0 from e),
 p as (select d.*, (select date from pe_td where i=d.t0-2) dm2, (select date from pe_td where i=d.t0+1) dp1, (select date from pe_td where i=d.t0+61) dp61 from d where d.t0 is not null)
 select p.*,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dm2 order by date desc limit 1) pm2,
  (select closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp1 order by date desc limit 1) pp1,
  (select s.closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61 order by date desc limit 1) pp61,
  (select max(s.date) from sh_sep s where s.permaticker=p.permaticker and s.date<=p.dp61) dlast
 from p where p.dp61 is not null;
 insert into runner_settings(key,value) values ('pe_ev_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
