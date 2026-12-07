CREATE OR REPLACE FUNCTION public.pe_ct_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 create table if not exists pe_ctd as
 select h.tier, h.dec, s.date, avg(s.r) r, count(*) n
 from (select e.permaticker, e.tier, e.dec, (select date from pe_td where i=e.t0+1) d1, e.dp61 from pe_r4 e where e.dec in (1,10)) h
 cross join lateral (select date, closeadj/lag(closeadj) over (order by date) - 1 r from sh_sep x where x.permaticker=h.permaticker and x.date between h.d1 and h.dp61) s
 where s.r is not null group by 1,2,3;
 insert into runner_settings(key,value) values ('pe_ct_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
