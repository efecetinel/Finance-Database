CREATE OR REPLACE FUNCTION public.pe_ex_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 create table if not exists pe_ex as
 select r.permaticker, r.tier, r.ea, x.o0, x.c_1, x.v0, x.v20, x.dv20, x.nd
 from pe_r2 r join pe_ev e on e.permaticker=r.permaticker and e.ea=r.ea and e.tier=r.tier
 cross join lateral (
   select max(s.open) filter (where s.date=t0.date) o0,
          max(s.volume) filter (where s.date=t0.date) v0,
          (select s2.close from sh_sep s2 where s2.permaticker=r.permaticker and s2.date<t0.date and s2.date>=tm.date order by s2.date desc limit 1) c_1,
          avg(s.volume) filter (where s.date<t0.date) v20,
          avg(s.volume*s.close) filter (where s.date<t0.date) dv20,
          count(*) filter (where s.date<t0.date) nd
   from pe_td t0 join pe_td tm on tm.i=t0.i-20
   join sh_sep s on s.permaticker=r.permaticker and s.date between tm.date and t0.date
   where t0.i=e.t0 group by t0.date, tm.date) x;
 insert into runner_settings(key,value) values ('pe_ex_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
