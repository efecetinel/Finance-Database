CREATE OR REPLACE FUNCTION public.pe_ct3_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 -- Tüm bilançolar portföyü (aynı yöntem): her olay t0+1 kapanışında eşit tutarla girer, 60 gün buy & hold
 create table if not exists pe_ctd_all as
 select h.tier, s.date, sum(s.dv)/sum(s.vp) r, count(*) n
 from (select e.permaticker, e.tier, (select date from pe_td where i=e.t0+1) d1, e.dp61 from pe_r4 e) h
 cross join lateral (select x.date, (x.closeadj - lag(x.closeadj) over w)/first_value(x.closeadj) over w dv, lag(x.closeadj) over w / first_value(x.closeadj) over w vp
   from sh_sep x where x.permaticker=h.permaticker and x.date between h.d1 and h.dp61 window w as (order by x.date)) s
 where s.dv is not null group by 1,2;
 insert into runner_settings(key,value) values ('pe_ct3_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
